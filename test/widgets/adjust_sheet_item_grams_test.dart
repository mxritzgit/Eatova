// P8-02 / P8-09 — the gram field of the component adjust sheet.
//
// P8-02: the row printed the RAW typed value while kcal, total card and save
// path all ran through `clampPortionGrams` (1..10000 g). Typing 12000 read
// "12000 g · <kcal for 10000 g>", the card below read "10000 g" and
// "Übernehmen" silently saved 10000 g. Clearing a field showed "0 g · 0 kcal"
// in the row while the total kept counting 1 g for the same item.
//
// `model_limits.dart` states the project line: REJECT what the user types,
// never bend it ("Clamping 755 kg to 300 kg silently falsifies the input").
// So an implausible weight now locks the button and says why; row and total
// keep citing the last valid value — one number, not two.
//
// P8-09: `controller.text = …` collapses the selection to offset -1
// (editable_text.dart), and the stepper does not pull focus off the field, so
// the next typed digits landed at the START of the number.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/models/meal_analysis_result.dart';
import 'package:eatova/src/models/meal_component.dart';
import 'package:eatova/src/widgets/design/design.dart' show PrimaryActionButton;
import 'package:eatova/src/widgets/meal/meal_widgets.dart';

import '../support/harness.dart';

/// One component, 100 g / 521 kcal — the density is consistent, so every number
/// in this suite is easy to follow: n g are 5,21 * n kcal.
const _einPosten = MealAnalysisResult(
  mealName: 'Nussmus',
  caloriesKcal: 521,
  estimatedGrams: 100,
  kcalPer100G: 521,
  protein: '20 g',
  carbs: '12 g',
  fat: '45 g',
  confidence: 'Mittel',
  portionNotes: 'Testposten.',
  sourceLabel: 'Foto-KI',
  items: [
    MealComponent(
      name: 'Nussmus',
      grams: 100,
      caloriesKcal: 521,
      kcalPer100G: 521,
    ),
  ],
);

/// A scan hit whose single component carries 0 g — `clampMealEstimatedG`
/// starts at 0, so the model may deliver exactly this. The start value never
/// runs through the field listener, so before P8-02b it reached "Übernehmen"
/// unflagged and was saved as 1 g.
const _nullGramm = MealAnalysisResult(
  mealName: 'Suppe',
  caloriesKcal: 120,
  estimatedGrams: 0,
  kcalPer100G: 60,
  protein: '-',
  carbs: '-',
  fat: '-',
  confidence: 'Mittel',
  portionNotes: 'Testposten.',
  sourceLabel: 'Foto-KI',
  items: [
    MealComponent(name: 'Suppe', grams: 0, caloriesKcal: 120, kcalPer100G: 60),
  ],
);

/// Two components, so "eine Zeile ist ungültig" can be told apart from
/// "das ganze Sheet ist ungültig".
const _zweiPosten = MealAnalysisResult(
  mealName: 'Bowl',
  caloriesKcal: 300,
  estimatedGrams: 200,
  kcalPer100G: 150,
  protein: '-',
  carbs: '-',
  fat: '-',
  confidence: 'Mittel',
  portionNotes: 'Testmahlzeit.',
  sourceLabel: 'Foto-KI',
  items: [
    MealComponent(
      name: 'Reis',
      grams: 100,
      caloriesKcal: 100,
      kcalPer100G: 100,
    ),
    MealComponent(
      name: 'Bohnen',
      grams: 100,
      caloriesKcal: 200,
      kcalPer100G: 200,
    ),
  ],
);

Widget _host(MealAnalysisResult result, void Function(Object?) onResult) {
  return localizedApp(
    Builder(
      builder: (context) => TextButton(
        key: const ValueKey('open-adjust'),
        onPressed: () async =>
            onResult(await showWeightAdjustmentSheet(context, result)),
        child: const Text('anpassen'),
      ),
    ),
    reducedMotion: false,
    safeArea: false,
  );
}

Future<void> _oeffne(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('open-adjust')));
  await tester.pumpAndSettle();
}

Finder _feld(int index) =>
    find.byKey(ValueKey('analyse-item-weight-input-$index'));

TextEditingController _controller(WidgetTester tester, int index) =>
    tester.widget<TextField>(_feld(index)).controller!;

/// The stepper buttons live INSIDE the item card; the "Bestandteil hinzufügen"
/// button outside it also carries `Icons.add_rounded`, hence the descendant.
Finder _stepper(int index, IconData icon) => find.descendant(
  of: find.byKey(ValueKey('analyse-item-card-$index')),
  matching: find.byIcon(icon),
);

Future<void> _tippe(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// `true` if "Übernehmen" is tappable.
bool _uebernehmenAktiv(WidgetTester tester) {
  final button = tester.widget<PrimaryActionButton>(
    find.byKey(const ValueKey('analyse-save-weight-button')),
  );
  return button.onTap != null;
}

/// `true` if der Sheet sich ohne Nachfrage schliessen laesst — genau
/// `PopScope.canPop`, also `!_dirty`.
bool _kannSchliessen(WidgetTester tester) {
  return tester
      .widget<PopScope<List<MealComponent>?>>(
        find.byType(PopScope<List<MealComponent>?>),
      )
      .canPop;
}

/// `true` if „Hinzufuegen" im Dialog tappbar ist.
bool _hinzufuegenAktiv(WidgetTester tester) {
  final button = tester.widget<FilledButton>(
    find.byKey(const ValueKey('analyse-add-item-save')),
  );
  return button.onPressed != null;
}

String _dialogText(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

Future<void> _oeffneDialog(WidgetTester tester) async {
  final knopf = find.byKey(const ValueKey('analyse-item-add-button'));
  await tester.ensureVisible(knopf);
  await tester.pumpAndSettle();
  await tester.tap(knopf);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('analyse-add-item-name')), findsOneWidget);
}

Future<void> _fuelleDialog(
  WidgetTester tester, {
  String? name,
  String? gramm,
  String? kcal,
}) async {
  if (name != null) {
    await tester.enterText(
      find.byKey(const ValueKey('analyse-add-item-name')),
      name,
    );
  }
  if (gramm != null) {
    await tester.enterText(
      find.byKey(const ValueKey('analyse-add-item-grams')),
      gramm,
    );
  }
  if (kcal != null) {
    await tester.enterText(
      find.byKey(const ValueKey('analyse-add-item-kcal')),
      kcal,
    );
  }
  await tester.pumpAndSettle();
}

/// Every `<n> g · <k> kcal` line the sheet currently renders, as (g, kcal).
List<(int, int)> _postenZeilen(WidgetTester tester) {
  final muster = RegExp(r'^(\d+) g · (\d+) kcal$');
  return tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => t.data)
      .whereType<String>()
      .map(muster.firstMatch)
      .whereType<RegExpMatch>()
      .map((m) => (int.parse(m.group(1)!), int.parse(m.group(2)!)))
      .toList(growable: false);
}

void main() {
  group('P8-02 — zu grosse Gewichte werden abgelehnt, nicht gebogen', () {
    testWidgetsRobust(
      '12000 g sperrt Übernehmen mit sichtbarem Grund; Zeile und Summenkarte '
      'nennen dieselbe, letzte gültige Zahl',
      (tester) async {
        Object? gespeichert;
        await tester.pumpWidget(_host(_einPosten, (v) => gespeichert = v));
        await _oeffne(tester);
        expect(_uebernehmenAktiv(tester), isTrue);

        await tester.enterText(_feld(0), '12000');
        await tester.pumpAndSettle();

        expect(
          _uebernehmenAktiv(tester),
          isFalse,
          reason:
              'Ein unmögliches Gewicht darf nicht still gekürzt gespeichert '
              'werden.',
        );
        // Der Grund muss sichtbar sein — an der Zeile UND am gesperrten Knopf.
        expect(
          find.byKey(const ValueKey('analyse-item-weight-hint-0')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('analyse-invalid-weight-hint')),
          findsOneWidget,
        );
        expect(find.textContaining('10.000'), findsWidgets);

        // Vorher: Zeile "12000 g · 52100 kcal", Karte "10000 g ≈ 52100 kcal".
        expect(
          _postenZeilen(tester),
          const [(100, 521)],
          reason:
              'Die Zeile muss den letzten gültigen Wert zeigen, nicht den '
              'getippten Unsinn.',
        );
        expect(find.text('100 g ≈ 521 kcal'), findsOneWidget);
        expect(find.textContaining('12000 g'), findsNothing);

        // Und nichts wurde gespeichert.
        expect(gespeichert, isNull);
      },
    );

    testWidgetsRobust(
      'ein geleertes Feld zeigt in Zeile und Summe dasselbe',
      (tester) async {
        await tester.pumpWidget(_host(_einPosten, (_) {}));
        await _oeffne(tester);

        await tester.enterText(_feld(0), '');
        await tester.pumpAndSettle();

        // Vorher: Zeile "0 g · 0 kcal", Karte "1 g ≈ 5 kcal".
        expect(_postenZeilen(tester), const [(100, 521)]);
        expect(find.text('100 g ≈ 521 kcal'), findsOneWidget);
        expect(_uebernehmenAktiv(tester), isFalse);
        expect(
          find.byKey(const ValueKey('analyse-item-weight-hint-0')),
          findsOneWidget,
        );
        // Continue through the same IME connection, without another tap.
        // Entering and leaving the dirty state must both keep focus.
        expect(tester.testTextInput.hasAnyClients, isTrue);
        tester.testTextInput.enterText('100');
        await tester.pumpAndSettle();
        expect(_kannSchliessen(tester), isTrue);
        expect(tester.testTextInput.hasAnyClients, isTrue);
        tester.testTextInput.enterText('120');
        await tester.pumpAndSettle();
        expect(_postenZeilen(tester), const [(120, 625)]);
      },
    );

    testWidgetsRobust(
      'die Korrektur macht Übernehmen wieder frei und speichert genau sie',
      (tester) async {
        Object? gespeichert;
        await tester.pumpWidget(_host(_einPosten, (v) => gespeichert = v));
        await _oeffne(tester);

        await tester.enterText(_feld(0), '12000');
        await tester.pumpAndSettle();
        expect(_uebernehmenAktiv(tester), isFalse);

        await tester.enterText(_feld(0), '300');
        await tester.pumpAndSettle();
        expect(_uebernehmenAktiv(tester), isTrue);
        expect(
          find.byKey(const ValueKey('analyse-item-weight-hint-0')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('analyse-invalid-weight-hint')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const ValueKey('analyse-save-weight-button')),
        );
        await tester.pumpAndSettle();

        final posten = gespeichert as List<MealComponent>;
        expect(posten.single.grams, 300);
        expect(posten.single.caloriesKcal, 1563);
      },
    );

    testWidgetsRobust(
      'nur die betroffene Zeile bekommt den Hinweis, gesperrt ist alles',
      (tester) async {
        await tester.pumpWidget(_host(_zweiPosten, (_) {}));
        await _oeffne(tester);

        await tester.enterText(_feld(1), '0');
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('analyse-item-weight-hint-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('analyse-item-weight-hint-0')),
          findsNothing,
        );
        expect(_uebernehmenAktiv(tester), isFalse);
        // Beide Zeilen zeigen weiter ihren letzten gültigen Wert.
        expect(_postenZeilen(tester), const [(100, 100), (100, 200)]);
      },
    );

    testWidgetsRobust(
      'auch ein einzelner Posten darf die Kaloriengrenze nicht ueberschreiten',
      (tester) async {
        await tester.pumpWidget(_host(_einPosten, (_) {}));
        await _oeffne(tester);
        await tester.enterText(_feld(0), '2000');
        await tester.pumpAndSettle();
        expect(_uebernehmenAktiv(tester), isFalse);
        expect(find.textContaining('10.420 kcal'), findsWidgets);
        final stored = _einPosten.items.single.adjustedToGrams(2000);
        expect(stored.caloriesKcal, 10000);
      },
    );

    testWidgetsRobust(
      'Gesamtmakros begrenzen auch Posten ohne eigene Nährwertangaben',
      (tester) async {
        for (final itemized in [false, true]) {
          final meal = MealAnalysisResult(
            mealName: 'Reis',
            caloriesKcal: 100,
            estimatedGrams: 100,
            kcalPer100G: 100,
            protein: '3 g',
            carbs: '20 g',
            fat: '1 g',
            confidence: '',
            portionNotes: '',
            items: itemized ? [_zweiPosten.items.first] : const [],
          );
          await tester.pumpWidget(_host(meal, (_) {}));
          await _oeffne(tester);
          await tester.enterText(_feld(0), '5010');
          await tester.pumpAndSettle();
          expect(_uebernehmenAktiv(tester), isFalse, reason: 'items: $itemized');
          expect(find.text(deL10n.foodMacroRangeHint), findsOneWidget);
          await tester.enterText(_feld(0), '5000');
          await tester.pumpAndSettle();
          expect(_uebernehmenAktiv(tester), isTrue, reason: 'items: $itemized');
          await _tippe(
            tester,
            find.byKey(const ValueKey('analyse-save-weight-button')),
          );
        }
      },
    );

    testWidgetsRobust(
      'zwei gueltige Posten duerfen zusammen die Grenze nicht uebersteigen',
      (tester) async {
        await tester.pumpWidget(_host(_zweiPosten, (_) {}));
        await _oeffne(tester);

        // 100 kcal rice and 9902 kcal beans would save as 10000.
        await tester.enterText(_feld(1), '4951');
        await tester.pumpAndSettle();
        expect(_uebernehmenAktiv(tester), isFalse);
        expect(
          find.byKey(const ValueKey('analyse-invalid-weight-hint')),
          findsOneWidget,
        );

        await tester.enterText(_feld(1), '4950');
        await tester.pumpAndSettle();
        expect(_uebernehmenAktiv(tester), isTrue);
      },
    );

    testWidgetsRobust(
      'ein entfernter Posten mit Unsinn im Feld blockiert nicht mehr',
      (tester) async {
        await tester.pumpWidget(_host(_zweiPosten, (_) {}));
        await _oeffne(tester);

        await tester.enterText(_feld(1), '99999');
        await tester.pumpAndSettle();
        expect(_uebernehmenAktiv(tester), isFalse);

        await _tippe(tester, find.byKey(const ValueKey('analyse-item-remove-1')));
        expect(_uebernehmenAktiv(tester), isTrue);
      },
    );
  });

  // P8-02b: derselbe stille Klemm-Pfad lebte an zwei weiteren Stellen, weil
  // `ungueltig` nur im Controller-Listener gesetzt wurde — und der feuert fuer
  // den Anfangstext nie.
  // The bound itself (accepted) and bound + 1 (rejected with its hint) for the
  // dialog's gram and kcal fields: review0829_sheet_limits_binding_test.dart.
  group('P8-02b — der Dialog „Bestandteil hinzufuegen"', () {
    testWidgetsRobust(
      'sechs Ziffern kommen gar nicht erst ins Feld',
      (tester) async {
        await tester.pumpWidget(_host(_einPosten, (_) {}));
        await _oeffne(tester);
        await _oeffneDialog(tester);

        await _fuelleDialog(tester, name: 'Riesenportion', gramm: '123456');

        // Wie an der Postenzeile: fuenf Ziffern, weil die Obergrenze fuenf hat.
        expect(_dialogText(tester, 'analyse-add-item-grams'), '12345');
        expect(_hinzufuegenAktiv(tester), isFalse);
      },
    );

    testWidgetsRobust(
      'die Korrektur gibt Hinzufuegen frei und legt genau diesen Posten an',
      (tester) async {
        await tester.pumpWidget(_host(_einPosten, (_) {}));
        await _oeffne(tester);
        await _oeffneDialog(tester);

        await _fuelleDialog(
          tester,
          name: 'Riesenportion',
          gramm: '99999',
          kcal: '9000',
        );
        expect(
          _hinzufuegenAktiv(tester),
          isFalse,
          reason:
              'Vorher: aktiv, ohne Hinweis — gespeichert wurden 10000 g statt '
              'der getippten 99999.',
        );
        expect(
          find.byKey(const ValueKey('analyse-add-item-grams-hint')),
          findsOneWidget,
        );

        await _fuelleDialog(tester, gramm: '200', kcal: '900');
        expect(_hinzufuegenAktiv(tester), isTrue);

        await tester.tap(find.byKey(const ValueKey('analyse-add-item-save')));
        await tester.pumpAndSettle();

        expect(find.text('Riesenportion'), findsOneWidget);
        expect(_postenZeilen(tester), const [(100, 521), (200, 900)]);
      },
    );
  });

  group('P8-02b — ein Posten, der schon mit 0 g aufgeht', () {
    testWidgetsRobust(
      '0 g sperrt Uebernehmen sofort, statt still 1 g zu speichern',
      (tester) async {
        Object? gespeichert;
        await tester.pumpWidget(_host(_nullGramm, (v) => gespeichert = v));
        await _oeffne(tester);

        expect(
          _uebernehmenAktiv(tester),
          isFalse,
          reason:
              'Vorher: aktiv und ohne Hinweis — gespeichert wurde 1 g fuer '
              'einen Posten, den niemand angefasst hat.',
        );
        expect(
          find.byKey(const ValueKey('analyse-item-weight-hint-0')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('analyse-invalid-weight-hint')),
          findsOneWidget,
        );
        // Zeile und Summenkarte bleiben einig (diese Haelfte war schon heil).
        expect(_postenZeilen(tester), const [(1, 1)]);
        expect(gespeichert, isNull);
        expect(
          _kannSchliessen(tester),
          isTrue,
          reason:
              'Unberuehrt gilt das Sheet nicht als geaendert: ein von Anfang '
              'an ungueltiger Posten darf nicht bei jedem Schliessen nach '
              '„Aenderungen verwerfen?" fragen.',
        );
      },
    );

    testWidgetsRobust(
      'ein gueltiges Gewicht macht Uebernehmen frei und speichert genau es',
      (tester) async {
        Object? gespeichert;
        await tester.pumpWidget(_host(_nullGramm, (v) => gespeichert = v));
        await _oeffne(tester);

        await tester.enterText(_feld(0), '250');
        await tester.pumpAndSettle();
        expect(_uebernehmenAktiv(tester), isTrue);
        expect(_kannSchliessen(tester), isFalse);

        await tester.tap(
          find.byKey(const ValueKey('analyse-save-weight-button')),
        );
        await tester.pumpAndSettle();

        final posten = gespeichert! as List<MealComponent>;
        expect(posten.single.grams, 250);
      },
    );
  });

  group('P8-09 — der Stepper laesst den Cursor am Ende stehen', () {
    testWidgetsRobust(
      'nach + steht die Auswahl am Textende, nicht auf -1',
      (tester) async {
        await tester.pumpWidget(_host(_einPosten, (_) {}));
        await _oeffne(tester);

        // Fokus wie beim echten Tippen: erst ins Feld, dann steppen. Der
        // Stepper zieht ihn nicht ab, also entscheidet die Auswahl, wo die
        // naechste Ziffer landet.
        await tester.showKeyboard(_feld(0));
        await tester.pumpAndSettle();

        // Ein Schritt aktiviert den Schutz vor Verwerfen, der zweite
        // bearbeitet das bereits geänderte Gewicht.
        await _tippe(tester, _stepper(0, Icons.add_rounded));
        await _tippe(tester, _stepper(0, Icons.add_rounded));

        final controller = _controller(tester, 0);
        expect(controller.text, '120');
        expect(
          controller.selection.isValid,
          isTrue,
          reason:
              'controller.text setzt die Auswahl auf offset -1 — die '
              'naechsten Ziffern landen dann am Textanfang.',
        );
        expect(controller.selection.isCollapsed, isTrue);
        expect(controller.selection.baseOffset, controller.text.length);
      },
    );

    testWidgetsRobust(
      'auch nach - und nach einem Longpress steht der Cursor am Ende',
      (tester) async {
        await tester.pumpWidget(_host(_einPosten, (_) {}));
        await _oeffne(tester);
        await tester.showKeyboard(_feld(0));
        await tester.pumpAndSettle();

        await _tippe(tester, _stepper(0, Icons.remove_rounded));
        var controller = _controller(tester, 0);
        expect(controller.text, '90');
        expect(controller.selection.baseOffset, 2);

        final plus = _stepper(0, Icons.add_rounded);
        await tester.ensureVisible(plus);
        await tester.pumpAndSettle();
        await tester.longPress(plus);
        await tester.pumpAndSettle();
        controller = _controller(tester, 0);
        expect(controller.text, '140');
        expect(controller.selection.baseOffset, 3);
      },
    );

    testWidgetsRobust(
      'der Stepper bleibt in seinen Grenzen und aktualisiert Zeile und Summe',
      (tester) async {
        await tester.pumpWidget(_host(_einPosten, (_) {}));
        await _oeffne(tester);

        // Gegen die untere Grenze steppen ist eine Geste ohne Zahl — dort ist
        // Klemmen richtig, anders als beim Tippen.
        for (var i = 0; i < 12; i++) {
          await _tippe(tester, _stepper(0, Icons.remove_rounded));
        }

        final controller = _controller(tester, 0);
        expect(controller.text, '1');
        expect(controller.selection.baseOffset, 1);
        expect(_postenZeilen(tester), const [(1, 5)]);
        expect(find.text('1 g ≈ 5 kcal'), findsOneWidget);
        expect(_uebernehmenAktiv(tester), isTrue);
      },
    );
  });
}
