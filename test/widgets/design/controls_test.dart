import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:eatova/src/theme/app_icons.dart';
import 'package:eatova/src/theme/app_theme.dart';
import 'package:eatova/src/theme/app_tokens.dart';
import 'package:eatova/src/widgets/design/controls.dart';
import 'package:eatova/src/widgets/design/app_icon.dart';

import 'design_harness.dart';

const List<AppNavItem> _navItems = <AppNavItem>[
  AppNavItem(
    icon: AppSymbol.food,
    label: 'Food',
  ),
  AppNavItem(
    icon: AppSymbol.recipes,
    label: 'Rezepte',
  ),
  AppNavItem(
    icon: AppSymbol.coach,
    label: 'Coach',
  ),
];

/// The nav bar where the shell mounts it: a floating bottom bar over an
/// extended body, in the dark app theme.
Widget _navShell(Widget nav, {Widget? body}) => MaterialApp(
  theme: buildEatovaTheme(Brightness.dark),
  home: Scaffold(
    extendBody: true,
    body: KeyedSubtree(
      key: const ValueKey('nav-body'),
      child: body ?? const SizedBox.expand(),
    ),
    bottomNavigationBar: nav,
  ),
);

void main() {
  group('AppIconButton und AppStepper', () {
    // Every icon-only action and every stepper of the app goes through these
    // two, so the floors live here: a 44 px target even where the disc is
    // 36 (a tap on its margin still counts), a spoken name, a disabled state
    // that is reported, and one adjustable stepper node.
    testWidgets('jeder Ton und jede Groesse traegt ein beschriftetes 44er-Ziel '
        'und meldet "deaktiviert"; der Stepper ist ein einstellbarer Knoten', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      const button = ValueKey<String>('icon-button');
      for (final size in IconButtonSize.values) {
        for (final tone in IconButtonTone.values) {
          for (final enabled in <bool>[true, false]) {
            final row = '${tone.name}/${size.name}/${enabled ? 'an' : 'aus'}';
            var taps = 0;
            await tester.pumpWidget(
              designHarness(
                Center(
                  child: AppIconButton(
                    key: button,
                    icon: AppIcons.edit,
                    semanticLabel: 'Bearbeiten',
                    tone: tone,
                    size: size,
                    onTap: enabled ? () => taps++ : null,
                  ),
                ),
              ),
            );
            await expectLater(
              tester,
              meetsGuideline(iOSTapTargetGuideline),
              reason: row,
            );
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
              reason: row,
            );
            expect(
              tester.getSemantics(find.byKey(button)),
              isSemantics(
                label: 'Bearbeiten',
                isButton: true,
                hasEnabledState: true,
                isEnabled: enabled,
              ),
              reason: row,
            );
            // The corner of the target lies outside even the 36 px disc.
            final target = tester.getRect(find.byKey(button));
            await tester.tapAt(target.topLeft + const Offset(3, 3));
            expect(taps, enabled ? 1 : 0, reason: row);
          }
        }
      }

      var portions = 2;
      await tester.pumpWidget(
        designHarness(
          StatefulBuilder(
            builder: (context, setState) => Center(
              child: AppStepper(
                value: '$portions',
                semanticLabel: 'Portionen',
                increasedValue: '${portions + 1}',
                decreasedValue: '${portions - 1}',
                onDecrement: portions > 1
                    ? () => setState(() => portions--)
                    : null,
                onIncrement: () => setState(() => portions++),
              ),
            ),
          ),
        ),
      );
      final stepper = find.semantics.byLabel('Portionen');
      expect(
        tester.getSemantics(find.byType(AppStepper)),
        isSemantics(
          label: 'Portionen',
          value: '2',
          increasedValue: '3',
          decreasedValue: '1',
          hasIncreaseAction: true,
          hasDecreaseAction: true,
        ),
      );
      tester.semantics.increase(stepper);
      await tester.pump();
      expect(portions, 3, reason: 'Wischen nach oben erhoeht');
      tester.semantics.decrease(stepper);
      tester.semantics.decrease(stepper);
      await tester.pump();
      expect(portions, 1);
      // At the limit the minus button is off and the node offers no
      // decrease; the buttons keep their own names for touch exploration.
      expect(
        tester.getSemantics(find.byType(AppStepper)),
        isSemantics(label: 'Portionen', value: '1', hasDecreaseAction: false),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('Verringern')),
        isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
      );
      handle.dispose();
    });
  });

  group('IconTile', () {
    testWidgets('ohne Farbe faellt die Kachel auf t.tile zurueck',
        (tester) async {
      await tester.pumpWidget(
        designHarness(const IconTile(icon: Icons.bolt_rounded)),
      );

      expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
      expect(
        decorationOf(tester, find.byType(IconTile)).color,
        AppTokens.light.tile,
      );
      // On `tile` the neutral badge ink is right (IconBadge, 2026-11-01);
      // readableOnTint would only lighten it.
      expect(
        tester.widget<Icon>(find.byIcon(Icons.bolt_rounded)).color,
        AppTokens.light.inkMuted,
      );
    });

    // Review 2026-08-19: the full category colour on ~15 % of itself failed in
    // the August light palette (carb amber 2.2:1). Measured is the drawn glyph
    // against the drawn tile at the WCAG floor for graphical objects (3:1).
    // Since the redesign the raw tones clear 3:1 on their own tint too (light
    // protein/fat 3.30:1), so this guards the floor, not the readableOnTint
    // call (which holds 6.8:1 and more).
    testWidgets('der Glyph traegt 3:1 auf seiner eigenen Tint', (tester) async {
      for (final brightness in Brightness.values) {
        final t =
            brightness == Brightness.light ? AppTokens.light : AppTokens.dark;
        // The colours IconTile is really called with in production.
        for (final (name, ton) in <(String, Color)>[
          ('carbs', t.carbs),
          ('protein', t.protein),
          ('fat', t.fat),
          ('snack', t.snack),
          ('accent', t.accent),
          ('danger', t.danger),
        ]) {
          await tester.pumpWidget(
            designHarness(
              IconTile(icon: Icons.bolt_rounded, color: ton),
              brightness: brightness,
            ),
          );
          // MaterialApp animates a theme change; read the settled palette.
          await tester.pumpAndSettle();
          // The tile is translucent and is drawn on the card surface.
          final grund = Color.alphaBlend(
            decorationOf(tester, find.byType(IconTile)).color!,
            t.surf,
          );
          final glyph =
              tester.widget<Icon>(find.byIcon(Icons.bolt_rounded)).color!;
          expect(
            contrastRatio(glyph, grund),
            greaterThanOrEqualTo(3.0),
            reason: '$name (${brightness.name}): Glyph $glyph auf $grund',
          );
        }
      }
    });

    testWidgets('mit Farbe wird die Kachel getoent', (tester) async {
      await tester.pumpWidget(
        designHarness(
          IconTile(icon: Icons.bolt_rounded, color: AppTokens.light.protein),
        ),
      );

      expect(
        decorationOf(tester, find.byType(IconTile)).color,
        AppTokens.light.protein.withValues(alpha: 0.15),
      );
    });
  });

  group('AppToggle', () {
    testWidgets('Tap meldet den invertierten Wert', (tester) async {
      bool? received;
      await tester.pumpWidget(
        designHarness(
          AppToggle(value: false, onChanged: (v) => received = v),
        ),
      );

      await tester.tap(find.byType(AppToggle));
      expect(received, isTrue);

      await tester.pumpWidget(
        designHarness(AppToggle(value: true, onChanged: (v) => received = v)),
      );
      await tester.tap(find.byType(AppToggle));
      expect(received, isFalse);
    });

    testWidgets('enabled:false schluckt den Tap und daempft die Deckkraft',
        (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        designHarness(
          AppToggle(value: true, enabled: false, onChanged: (_) => calls++),
        ),
      );

      await tester.tap(find.byType(AppToggle), warnIfMissed: false);
      expect(calls, 0);

      final opacity = tester.widget<Opacity>(
        find
            .descendant(
              of: find.byType(AppToggle),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(opacity.opacity, lessThan(1.0));
    });

    testWidgets('Semantik meldet den Schaltzustand', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        designHarness(AppToggle(value: true, onChanged: (_) {})),
      );
      expect(
        tester.getSemantics(find.byType(AppToggle)),
        isSemantics(isToggled: true),
      );

      await tester.pumpWidget(
        designHarness(AppToggle(value: false, onChanged: (_) {})),
      );
      expect(
        tester.getSemantics(find.byType(AppToggle)),
        isSemantics(isToggled: false),
      );
      handle.dispose();
    });
  });

  group('FilterChipPill', () {
    testWidgets('Kleiner Filter hat ein eigenes zugängliches Tippziel', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        designHarness(
          Align(
            child: FilterChipPill(
              label: 'Fruehstueck',
              semanticLabel: 'Mahlzeit Frühstück',
              size: FilterChipSize.sm,
              selected: false,
              onTap: () => taps++,
            ),
          ),
        ),
      );

      final chip = find.byType(FilterChipPill);
      expect(tester.getSize(chip).height, greaterThanOrEqualTo(44));
      expect(
        tester.getSemantics(chip),
        isSemantics(label: 'Mahlzeit Frühstück', isButton: true, hasTapAction: true),
      );
      await tester.tap(chip);
      expect(taps, 1);
    });

    testWidgets('folgt dem Design: 44 px Pille, 14/700, Akzent vs. Karte',
        (tester) async {
      const t = AppTokens.dark;
      Future<void> pump({required bool selected}) => tester.pumpWidget(
            designHarness(
              Align(child: FilterChipPill(label: 'Alle', selected: selected)),
              brightness: Brightness.dark,
            ),
          );
      BoxDecoration ring() => tester
          .widget<Container>(
            find
                .descendant(
                  of: find.byType(FilterChipPill),
                  matching: find.byType(Container),
                )
                .first,
          )
          .decoration! as BoxDecoration;
      Color fill() => tester
          .widget<Material>(
            find
                .descendant(
                  of: find.byType(FilterChipPill),
                  matching: find.byType(Material),
                )
                .first,
          )
          .color!;
      TextStyle label() => tester.widget<Text>(find.text('Alle')).style!;

      await pump(selected: false);
      // 44 px since 2026-10-03: the pill is its own tap target.
      expect(tester.getSize(find.byType(FilterChipPill)).height, 44);
      expect(fill(), t.surf);
      expect(ring().border, Border.all(color: t.lineStrong));
      expect(ring().borderRadius, BorderRadius.circular(rPill));
      expect(label().color, t.inkMuted);
      expect(label().fontSize, 14);
      expect(label().fontWeight, FontWeight.w700);

      await pump(selected: true);
      expect(fill(), t.accentFill);
      expect(ring().border, Border.all(color: t.accentFill));
      expect(label().color, t.onAccentFill);
      expect(label().fontWeight, FontWeight.w700);
    });
  });

  group('HeaderIconButton', () {
    Material materialOf(WidgetTester tester) => tester.widget<Material>(
          find
              .descendant(
                of: find.byType(HeaderIconButton),
                matching: find.byType(Material),
              )
              .first,
        );

    testWidgets('neutral: 44-px-Kreis, softFill ohne Umriss, inkMuted-Glyphe',
        (tester) async {
      final handle = tester.ensureSemantics();
      var taps = 0;
      await tester.pumpWidget(
        designHarness(
          Align(
            child: HeaderIconButton(
              icon: Icons.calendar_today_rounded,
              semanticLabel: 'Kalender',
              onTap: () => taps++,
            ),
          ),
          brightness: Brightness.dark,
        ),
      );
      const t = AppTokens.dark;

      expect(tester.getSize(find.byType(HeaderIconButton)), const Size(44, 44));
      final material = materialOf(tester);
      expect(material.color, t.softFill);
      expect(material.shape, const CircleBorder());
      expect(
        tester.widget<Icon>(find.byIcon(Icons.calendar_today_rounded)).color ??
            IconTheme.of(
              tester.element(find.byIcon(Icons.calendar_today_rounded)),
            ).color,
        t.inkMuted,
      );
      expect(
        tester.getSemantics(find.byType(HeaderIconButton)),
        isSemantics(isButton: true, label: 'Kalender', hasTapAction: true),
      );
      await tester.tap(find.byType(HeaderIconButton));
      expect(taps, 1);
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('primary: Akzentfuellung, on-accent-Glyphe, kein Umriss',
        (tester) async {
      await tester.pumpWidget(
        designHarness(
          Align(
            child: HeaderIconButton(
              icon: Icons.add_rounded,
              semanticLabel: 'Neu',
              tone: HeaderIconTone.primary,
              onTap: () {},
            ),
          ),
          brightness: Brightness.dark,
        ),
      );
      const t = AppTokens.dark;

      final material = materialOf(tester);
      expect(material.color, t.accentFill);
      expect(material.shape, const CircleBorder());
      expect(
        IconTheme.of(tester.element(find.byIcon(Icons.add_rounded))).color,
        t.onAccentFill,
      );
    });
  });

  group('PrimaryActionButton', () {
    testWidgets('zeigt Label und Icon und meldet den Tap', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        designHarness(
          PrimaryActionButton(
            label: 'Essen eintragen',
            icon: Icons.add_rounded,
            onTap: () => taps++,
          ),
        ),
      );

      expect(find.text('Essen eintragen'), findsOneWidget);
      expect(find.byIcon(Icons.add_rounded), findsOneWidget);
      await tester.tap(find.byType(PrimaryActionButton));
      expect(taps, 1);
    });

    // The paywall's buy label cross-fades; a screen reader must not hear
    // the outgoing label next to the new one.
    testWidgets('ein wechselndes Label wird nur einmal vorgelesen',
        (tester) async {
      final semantics = tester.ensureSemantics();
      Widget knopf(String label) => designHarness(
            PrimaryActionButton(label: label, animateLabel: true, onTap: () {}),
          );
      await tester.pumpWidget(knopf('7 Tage gratis testen'));
      await tester.pumpWidget(knopf('Premium abonnieren'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('7 Tage gratis testen'), findsOneWidget,
          reason: 'mitten im Uebergang');
      expect(
        tester.getSemantics(find.byType(PrimaryActionButton)),
        isSemantics(label: 'Premium abonnieren', isButton: true),
      );
      semantics.dispose();
    });

    testWidgets('destructive faerbt die Flaeche auf danger', (tester) async {
      Material materialOf() => tester.widget<Material>(
            find
                .descendant(
                  of: find.byType(PrimaryActionButton),
                  matching: find.byType(Material),
                )
                .first,
          );

      // With a handler: without one the button draws its disabled fill
      // (alpha 0.38), and this test is about the fill hue.
      await tester.pumpWidget(
        designHarness(PrimaryActionButton(label: 'Speichern', onTap: () {})),
      );
      // Dark redesign: the primary action is the accent pill, label 800.
      expect(materialOf().color, AppTokens.light.accentFill);
      final label = tester.widget<Text>(find.text('Speichern')).style!;
      expect(label.color, AppTokens.light.onAccentFill);
      expect(label.fontWeight, FontWeight.w800);
      expect(materialOf().borderRadius, BorderRadius.circular(rButton));

      await tester.pumpWidget(
        designHarness(
          PrimaryActionButton(
            label: 'Loeschen',
            destructive: true,
            onTap: () {},
          ),
        ),
      );
      // A real red fill; `danger` stays the text tone.
      expect(materialOf().color, AppTokens.light.dangerFill);
      expect(
        tester.widget<Text>(find.text('Loeschen')).style!.color,
        AppTokens.light.onDangerFill,
      );
    });

    // Depth and light: locked is "not yet", a soft tint of its own accent
    // without light; arming lights it up and casts the accent glow.
    testWidgets('gesperrt: Akzent-Hauch ohne Licht, scharf leuchtet er',
        (tester) async {
      const t = AppTokens.dark;
      Widget button({VoidCallback? onTap}) => designHarness(
            PrimaryActionButton(label: 'Weiter', onTap: onTap),
            brightness: Brightness.dark,
          );
      final pill = find
          .descendant(
            of: find.byType(PrimaryActionButton),
            matching: find.byType(Material),
          )
          .first;
      Material material() => tester.widget<Material>(pill);
      // The cast light sits right around the pill.
      List<BoxShadow> light() => (tester
              .widget<DecoratedBox>(
                find
                    .ancestor(of: pill, matching: find.byType(DecoratedBox))
                    .first,
              )
              .decoration as BoxDecoration)
          .boxShadow!;

      await tester.pumpWidget(button());
      expect(
        material().color,
        t.accentFill.withValues(alpha: kLockedFillAlpha),
      );
      expect(
        tester.widget<Text>(find.text('Weiter')).style!.color,
        t.accentText.withValues(alpha: kLockedLabelAlpha),
      );
      expect(light(), isEmpty);

      await tester.pumpWidget(button(onTap: () {}));
      await tester.pumpAndSettle();
      expect(material().color, t.accentFill);
      expect(light().first.color, t.accentGlow);
    });

    // X-11: danger at 38 % over the dark ground mixed a muddy brown pill
    // with an unreadable `bg` label. Locked, the destructive action takes
    // the soft danger pair and arms into the filled pill once valid. Dark
    // only: widgets have no brightness branch (repo_rules_test), so light
    // would read the same expression with other tokens.
    testWidgets(
      'gesperrt destruktiv: weicher Danger-Hauch statt brauner Flaeche',
      (tester) async {
        const t = AppTokens.dark;
        await tester.pumpWidget(
          designHarness(
            const PrimaryActionButton(label: 'Loeschen', destructive: true),
            brightness: Brightness.dark,
          ),
        );
        final material = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(PrimaryActionButton),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(material.color, t.danger.withValues(alpha: 0.12));
        expect(
          tester.widget<Text>(find.text('Loeschen')).style!.color,
          t.danger.withValues(alpha: 0.55),
        );
      },
    );
  });

  group('IconTile header', () {
    testWidgets('glyphSize und radius aendern nur die Kopf-Kachel', (
      tester,
    ) async {
      await tester.pumpWidget(
        designHarness(
          IconTile(
            icon: Icons.bolt_rounded,
            color: AppTokens.light.danger,
            size: 48,
            glyphSize: 22,
            radius: rControl,
          ),
        ),
      );
      expect(tester.widget<Icon>(find.byIcon(Icons.bolt_rounded)).size, 22);
      expect(
        decorationOf(tester, find.byType(IconTile)).borderRadius,
        BorderRadius.circular(rControl),
      );
      // The list-row default is untouched.
      await tester.pumpWidget(
        designHarness(const IconTile(icon: Icons.bolt_rounded)),
      );
      expect(tester.widget<Icon>(find.byIcon(Icons.bolt_rounded)).size, 16);
      expect(
        decorationOf(tester, find.byType(IconTile)).borderRadius,
        BorderRadius.circular(rChip),
      );
    });
  });

  group('AppNavBar', () {
    testWidgets('jedes Item traegt seinen nav-Key und meldet seinen Index',
        (tester) async {
      var picked = -1;
      await tester.pumpWidget(
        designHarness(
          AppNavBar(
            index: 0,
            onChanged: (i) => picked = i,
            items: _navItems,
          ),
        ),
      );

      expect(find.byKey(const ValueKey<String>('nav-Food')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('nav-Rezepte')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('nav-Coach')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('nav-Coach')));
      expect(picked, 2);

      await tester.tap(find.byKey(const ValueKey<String>('nav-Rezepte')));
      expect(picked, 1);
    });

    testWidgets('das aktive Item ist als selected ausgezeichnet',
        (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        designHarness(
          AppNavBar(index: 1, onChanged: (_) {}, items: _navItems),
        ),
      );

      expect(
        tester.getSemantics(find.byKey(const ValueKey<String>('nav-Rezepte'))),
        isSemantics(isSelected: true, label: 'Rezepte'),
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey<String>('nav-Food'))),
        isSemantics(isSelected: false),
      );
      handle.dispose();
    });

    testWidgets('das aktive Item zeigt das gefuellte Icon', (tester) async {
      await tester.pumpWidget(
        designHarness(
          AppNavBar(index: 0, onChanged: (_) {}, items: _navItems),
        ),
      );

      final icons = tester.widgetList<AppIcon>(find.byType(AppIcon));
      expect(icons.singleWhere((icon) => icon.symbol == AppSymbol.food).selected,
          isTrue);
      expect(icons.singleWhere((icon) => icon.symbol == AppSymbol.recipes).selected,
          isFalse);
    });

    testWidgets('englische Labels, aber die Keys bleiben deutsch',
        (tester) async {
      await tester.pumpWidget(
        designHarness(
          AppNavBar(
            index: 0,
            onChanged: (_) {},
            items: const <AppNavItem>[
              AppNavItem(
                icon: AppSymbol.food,
                label: 'Recipes',
                keyId: 'Rezepte',
              ),
            ],
          ),
          locale: const Locale('en'),
        ),
      );

      // DESIGN_REFACTOR §6: the key is API and stays German even when the
      // visible label is translated.
      expect(find.byKey(const ValueKey<String>('nav-Rezepte')), findsOneWidget);
      expect(find.text('Recipes'), findsOneWidget);
    });

    testWidgets('iPhone: 68-px-Glasleiste 14 px vom Rand und 22 px ueber '
        'der Bildschirmkante, der Home-Indikator liegt darunter',
        (tester) async {
      pinIphone14Pro(tester);
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _navShell(AppNavBar(index: 0, onChanged: (_) {}, items: _navItems)),
      );

      final glass = tester.getRect(find.byKey(const ValueKey('nav-glass')));
      expect(glass.left, 14);
      expect(glass.right, 390 - 14);
      expect(glass.height, 68);
      // 22 px from the SCREEN edge: the 34 px home-indicator inset is only a
      // gesture strip, the design lets the bar reach into it.
      expect(glass.bottom, 844 - 22);
      expect(AppNavBar.bottomOffsetFor(34), 22);
      // The body runs under the bar and receives the band (offset, bar,
      // 12 px clearance) as padding: scroll ends and docks sit on top of it.
      expect(AppNavBar.reservedHeightFor(34), 22 + 68 + 12);
      expect(tester.getSize(find.byType(AppNavBar)).height, 22 + 68 + 12);
      final body = tester.element(find.byKey(const ValueKey('nav-body')));
      expect(MediaQuery.paddingOf(body).bottom, 22 + 68 + 12);
      expect(tester.getRect(find.byKey(const ValueKey('nav-body'))).bottom,
          844, reason: 'content scrolls under the bar, down to the edge');

      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      handle.dispose();
    });

    // Final review B-M1: the design's fade is 112 px from the screen edge,
    // 10 px more than the band; over a docked tab it ends at the dock line.
    testWidgets('der Verlauf ist 112 px hoch wie im Design, ueber einem Dock '
        'endet er an dessen Linie', (tester) async {
      pinIphone14Pro(tester);
      for (final (docked, top) in [(false, 844 - 112.0), (true, 844 - 102.0)]) {
        await tester.pumpWidget(
          _navShell(
            AppNavBar(
              index: 0,
              onChanged: (_) {},
              items: _navItems,
              docked: docked,
            ),
          ),
        );
        final fade = tester.getRect(find.byKey(const ValueKey('nav-fade')));
        expect(fade.top, top, reason: 'docked: $docked');
        expect(fade.bottom, 844);
        expect(
          tester.getSize(find.byType(AppNavBar)).height,
          22 + 68 + 12,
          reason: 'the claimed band stays the same',
        );
      }
    });

    testWidgets('Android-Gestenleiste (24 px): ebenfalls 22 px ueber der Kante',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
      tester.view.viewPadding = tester.view.padding;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _navShell(AppNavBar(index: 0, onChanged: (_) {}, items: _navItems)),
      );

      final glass = tester.getRect(find.byKey(const ValueKey('nav-glass')));
      expect(glass.bottom, 915 - 22);
      final body = tester.element(find.byKey(const ValueKey('nav-body')));
      expect(MediaQuery.paddingOf(body).bottom, 22 + 68 + 12);
    });

    testWidgets('Android-3-Tasten-Leiste (48 px): Leiste 8 px ueber der '
        'Systemleiste, Band waechst mit', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 48);
      tester.view.viewPadding = tester.view.padding;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _navShell(AppNavBar(index: 0, onChanged: (_) {}, items: _navItems)),
      );

      final glass = tester.getRect(find.byKey(const ValueKey('nav-glass')));
      expect(AppNavBar.bottomOffsetFor(48), 48 + 8);
      expect(glass.bottom, 915 - 48 - 8,
          reason: 'the bar must stay clear of the system buttons');
      final body = tester.element(find.byKey(const ValueKey('nav-body')));
      expect(MediaQuery.paddingOf(body).bottom, 48 + 8 + 68 + 12);
      expect(tester.getSize(find.byType(AppNavBar)).height, 48 + 8 + 68 + 12);
    });

    testWidgets('Glas, Umriss, Unschaerfe und Schatten kommen aus den Tokens',
        (tester) async {
      pinIphone14Pro(tester);
      await tester.pumpWidget(
        _navShell(AppNavBar(index: 0, onChanged: (_) {}, items: _navItems)),
      );
      const t = AppTokens.dark;

      final glass = tester
          .widget<DecoratedBox>(find.byKey(const ValueKey('nav-glass')))
          .decoration as BoxDecoration;
      expect(glass.color, t.navGlass);
      expect(glass.border, Border.all(color: t.lineStrong));
      expect(glass.borderRadius, BorderRadius.circular(rNav));

      final blur = tester.widget<BackdropFilter>(
        find.descendant(
          of: find.byType(AppNavBar),
          matching: find.byType(BackdropFilter),
        ),
      );
      expect(
        blur.filter,
        ImageFilter.blur(
          sigmaX: AppNavBar.blurSigma,
          sigmaY: AppNavBar.blurSigma,
        ),
      );

      final shadowed = tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byType(AppNavBar),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .where((d) => d.boxShadow != null);
      expect(shadowed.single.boxShadow, floatingShadow(t));
    });

    testWidgets('aktiv = Akzent-Kapsel und Akzent-Label in 800, '
        'inaktiv = ink3 in 600', (tester) async {
      pinIphone14Pro(tester);
      await tester.pumpWidget(
        _navShell(AppNavBar(index: 1, onChanged: (_) {}, items: _navItems)),
      );
      const t = AppTokens.dark;

      TextStyle label(String text) =>
          tester.widget<Text>(find.text(text)).style!;
      expect(label('Rezepte').color, t.accentText);
      expect(label('Rezepte').fontWeight, FontWeight.w800);
      expect(label('Rezepte').fontSize, 11);
      expect(label('Rezepte').fontFamily, AppType.uiFamily);
      for (final idle in <String>['Food', 'Coach']) {
        expect(label(idle).color, t.ink3);
        expect(label(idle).fontWeight, FontWeight.w600);
      }

      // One pill for the whole bar (it slides between items): it covers the
      // active item's 48x28 capsule slot, centred on its icon, and it is the
      // only accent capsule painted.
      final track = tester.renderObject(find.byKey(const ValueKey('nav-pill')));
      final pill = AppNavBar.debugPillRect(track)!;
      expect(pill.size, const Size(48, 28));
      expect(
        pill.center,
        offsetMoreOrLessEquals(
          tester.getCenter(
            find.byWidgetPredicate(
              (w) => w is AppIcon && w.symbol == AppSymbol.recipes,
            ),
          ),
        ),
      );
      expect(track, paints..rrect(color: t.accentTintStrong));
      expect(
        track,
        isNot(
          paints
            ..rrect(color: t.accentTintStrong)
            ..rrect(color: t.accentTintStrong),
        ),
      );

      final icons = tester.widgetList<AppIcon>(find.byType(AppIcon)).toList();
      expect(icons.map((icon) => icon.color), <Color>[
        t.ink3,
        t.accentText,
        t.ink3,
      ]);
      expect(icons.every((icon) => icon.size == 22), isTrue);
    });

    testWidgets('Fade und Luecken um die Leiste fangen keine Taps ab',
        (tester) async {
      pinIphone14Pro(tester);
      var bodyTaps = 0;
      var navTaps = 0;
      await tester.pumpWidget(
        _navShell(
          AppNavBar(index: 0, onChanged: (_) => navTaps++, items: _navItems),
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => bodyTaps++,
          ),
        ),
      );
      final glass = tester.getRect(find.byKey(const ValueKey('nav-glass')));

      // In the fade above the bar, in the side gap and below the bar.
      for (final point in <Offset>[
        Offset(glass.center.dx, glass.top - 10),
        Offset(glass.left / 2, glass.center.dy),
        Offset(glass.center.dx, glass.bottom + 10),
      ]) {
        await tester.tapAt(point);
      }
      expect(bodyTaps, 3);
      expect(navTaps, 0);

      await tester.tapAt(glass.center);
      expect(navTaps, 1);
    });
  });

  testWidgets('alle Bedienelemente rendern in hell und dunkel', (tester) async {
    pinPhoneViewport(tester);
    await expectRendersInBothBrightnesses(
      tester,
      () => Column(
        children: <Widget>[
          SquareIconButton(icon: Icons.chevron_left_rounded, onTap: () {}),
          const IconTile(icon: Icons.bolt_rounded),
          AppToggle(value: true, onChanged: (_) {}),
          const FilterChipPill(label: 'Alle', selected: true),
          const PrimaryActionButton(label: 'Essen eintragen'),
          AppNavBar(index: 0, onChanged: (_) {}, items: _navItems),
        ],
      ),
      scrollable: true,
    );
  });

  testWidgets('alle Bedienelemente ueberstehen textScaler 2.0',
      (tester) async {
    pinPhoneViewport(tester);
    await expectSurvivesTextScale(
      tester,
      Column(
        children: <Widget>[
          SquareIconButton(icon: Icons.chevron_left_rounded, onTap: () {}),
          const IconTile(icon: Icons.bolt_rounded),
          AppToggle(value: true, onChanged: (_) {}),
          const FilterChipPill(label: 'Fruehstueck', selected: true),
          const PrimaryActionButton(
            label: 'Essen eintragen',
            icon: Icons.add_rounded,
          ),
          AppNavBar(index: 0, onChanged: (_) {}, items: _navItems),
        ],
      ),
    );
  });
}
