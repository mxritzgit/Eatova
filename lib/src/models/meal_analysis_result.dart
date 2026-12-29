import 'dart:convert';

import 'package:intl/intl.dart';

import '../l10n/l10n.dart';
import '../services/food_kcal_db.dart';
import 'meal_component.dart';
import 'model_limits.dart';
import 'persisted_labels.dart';

/// Text marker for "macro unknown". Same string the parsers emit for missing
/// macros; `MacroProgress.add` adds 0 g for it and counts the entry as
/// missing, so nothing invented reaches the daily rings and the sums say
/// they are lower bounds.
const String _makroUnbekannt = '-';

/// The [MealResultSource.code] values as separate `static const`s, because an
/// instance-field access is not a valid constant expression and cannot be a
/// default parameter. [MealResultSource.code] reads from here — one value,
/// defined once.
abstract final class _MealResultSourceCodes {
  static const String aiEstimate = 'aiEstimate';
  static const String photoAi = 'photoAi';
  static const String openFoodFacts = 'OpenFoodFacts';
  static const String recipe = 'recipe';
  static const String manual = 'manual';
}

/// Same constant workaround as [_MealResultSourceCodes], for
/// [MealResultConfidence]. `high`/`medium`/`low` are the raw codes the model
/// itself returns, not a translation; the model value is the persisted code
/// and translation happens only at display time.
abstract final class _MealResultConfidenceCodes {
  static const String high = 'high';
  static const String medium = 'medium';
  static const String low = 'low';
  static const String unknown = 'unknown';
  static const String database = 'database';
  static const String recipe = 'recipe';
  static const String manual = 'manual';
}

/// Language-neutral origin classification of a scan result.
///
/// [MealAnalysisResult.sourceLabel] stays a raw `String` for backwards
/// compatibility (persistence and existing tests use string literals).
/// [resolve] maps that raw value to a known origin: the neutral [code], the
/// legacy German value ([legacyDe]), or — as a defensive line — the English
/// display text. No match -> `null`, and the caller shows the raw value
/// unchanged (pass-through, i18n-design.md §5).
enum MealResultSource {
  aiEstimate(_MealResultSourceCodes.aiEstimate, legacyDe: 'KI-Schätzung'),
  photoAi(_MealResultSourceCodes.photoAi, legacyDe: 'Foto-KI'),
  // Brand name — already neutral, code == legacyDe on purpose.
  openFoodFacts(
    _MealResultSourceCodes.openFoodFacts,
    legacyDe: 'OpenFoodFacts',
  ),
  recipe(_MealResultSourceCodes.recipe, legacyDe: 'Eatova Rezept'),
  // Manual entry. legacyDe is only a resolve alias — no legacy rows carry it.
  manual(_MealResultSourceCodes.manual, legacyDe: 'Manuell');

  const MealResultSource(this.code, {required this.legacyDe});

  /// The language-neutral persisted value (new rows and the
  /// `MealAnalysisResult` default). Fits the 80-char `sourceLabelMaxChars`
  /// limits, so no DB migration is needed.
  final String code;

  /// The legacy German value in older `logged_meals`/`favorite_meals` rows.
  final String legacyDe;

  /// Display text in the language of [l10n].
  String label(AppLocalizations l10n) => switch (this) {
    MealResultSource.aiEstimate => l10n.foodSourceAiEstimate,
    MealResultSource.photoAi => l10n.foodSourcePhotoAi,
    // Brand name, deliberately untranslated.
    MealResultSource.openFoodFacts => 'OpenFoodFacts',
    MealResultSource.recipe => l10n.foodSourceRecipe,
    MealResultSource.manual => l10n.foodSourceManual,
  };

  /// Maps a raw persisted `sourceLabel` to a known origin, or `null` for
  /// anything unknown (pass-through case, see class doc).
  static MealResultSource? resolve(String raw) {
    for (final value in values) {
      if (value.code == raw || value.legacyDe == raw) return value;
    }
    // Defensive: an English display label, in case one was ever persisted.
    for (final value in values) {
      if (value.label(enL10n) == raw) return value;
    }
    return null;
  }
}

/// Language-neutral confidence classification of a scan result — same pattern
/// as [MealResultSource], here for [MealAnalysisResult.confidence].
///
/// The field stays a raw `String` for the same compatibility reason as
/// `sourceLabel`. [resolve] maps it to the [code] (identical to what the model
/// already returns for `high`/`medium`/`low`), the legacy German value, or the
/// English display text.
enum MealResultConfidence {
  high(_MealResultConfidenceCodes.high, legacyDe: 'Hoch'),
  medium(_MealResultConfidenceCodes.medium, legacyDe: 'Mittel'),
  low(_MealResultConfidenceCodes.low, legacyDe: 'Niedrig'),
  unknown(_MealResultConfidenceCodes.unknown, legacyDe: 'Unbekannt'),
  database(_MealResultConfidenceCodes.database, legacyDe: 'Datenbank'),
  recipe(_MealResultConfidenceCodes.recipe, legacyDe: 'Rezept'),
  manual(_MealResultConfidenceCodes.manual, legacyDe: 'Eigene Angabe');

  const MealResultConfidence(this.code, {required this.legacyDe});

  /// The language-neutral persisted value.
  final String code;

  /// The legacy German value in older rows.
  final String legacyDe;

  /// Display text in the language of [l10n].
  String label(AppLocalizations l10n) => switch (this) {
    MealResultConfidence.high => l10n.foodConfidenceHigh,
    MealResultConfidence.medium => l10n.foodConfidenceMedium,
    MealResultConfidence.low => l10n.foodConfidenceLow,
    MealResultConfidence.unknown => l10n.foodConfidenceUnknown,
    MealResultConfidence.database => l10n.foodConfidenceDatabase,
    MealResultConfidence.recipe => l10n.foodConfidenceRecipe,
    MealResultConfidence.manual => l10n.foodConfidenceManual,
  };

  /// Maps a raw persisted `confidence` to a known level, or `null` for
  /// anything unknown (e.g. a model answer outside the agreed
  /// `high`/`medium`/`low` schema).
  static MealResultConfidence? resolve(String raw) {
    for (final value in values) {
      if (value.code == raw || value.legacyDe == raw) return value;
    }
    for (final value in values) {
      if (value.label(enL10n) == raw) return value;
    }
    return null;
  }
}

/// Language-neutral markers for the five hardcoded fallback texts written to
/// `portionNotes` — three from [MealAnalysisResult.fromEdgeFunction] when the
/// model returns no `explanation`, plus [manual] for
/// [MealAnalysisResult.manualEntry] and [quick] for
/// [MealAnalysisResult.quickEntry].
///
/// Only these five, not `portionNotes` in general: the field otherwise carries
/// real model free text (effectively user data, never translated) or the
/// adjustment sentences of `adjustedToGrams`/`adjustedToItems`
/// ([MealResultAdjustmentNote]).
enum MealResultPortionNote {
  autoSplit(
    'aiScanAutoSplitNote',
    legacyDe:
        'KI hat als Gesamtgericht erkannt — Bestandteile lokal '
        'aufgesplittet. Gramm und Kalorien pro Posten prüfen.',
  ),
  itemized(
    'aiScanItemizedNote',
    legacyDe:
        'KI-Schätzung aus dem Foto mit Einzelposten. Bitte '
        'Bestandteile und Gramm prüfen.',
  ),
  plain(
    'aiScanPlainNote',
    legacyDe:
        'KI-Schätzung aus dem Foto. Die Größe wurde nicht exakt '
        'vermessen; bitte Portion bestätigen oder Gewicht anpassen.',
  ),
  manual(
    'manualEntryNote',
    legacyDe: 'Nährwerte manuell nach Etikett eingetragen (pro 100 g).',
  ),
  // legacyDe is only a resolve alias — no legacy rows carry it.
  quick(
    'quickEntryNote',
    legacyDe: 'Gesamtwerte ohne Grammangabe eingetragen.',
  );

  const MealResultPortionNote(this.code, {required this.legacyDe});

  /// The language-neutral persisted value.
  final String code;

  /// The legacy German value in older rows.
  final String legacyDe;

  /// Display text in the language of [l10n].
  String text(AppLocalizations l10n) => switch (this) {
    MealResultPortionNote.autoSplit => l10n.foodScanNoteAutoSplit,
    MealResultPortionNote.itemized => l10n.foodScanNoteItemized,
    MealResultPortionNote.plain => l10n.foodScanNotePlain,
    MealResultPortionNote.manual => l10n.foodManualEntryNote,
    MealResultPortionNote.quick => l10n.foodQuickEntryNote,
  };

  /// Maps a raw persisted `portionNotes` to a known fallback text, or `null`
  /// for anything unknown (model free text, adjustment sentences, user data).
  static MealResultPortionNote? resolve(String raw) {
    for (final value in values) {
      if (value.code == raw || value.legacyDe == raw) return value;
    }
    for (final value in values) {
      if (value.text(enL10n) == raw) return value;
    }
    return null;
  }
}

/// Language-neutral encoding of the product note that
/// [MealAnalysisResult.fromOpenFoodFacts] writes into `portionNotes`
/// (Komplettreview 2026-08-19, finding 4).
///
/// A fixed marker is not enough here: the note carries variables (barcode,
/// brand, package size, database serving). Persisted is [_prefix] plus those
/// four values as JSON; it is resolved only at display time ([text]). Under
/// [deL10n] the result is word-for-word the previous German paragraph.
///
/// [resolve] also recognises that legacy German paragraph and reads its four
/// values back via [_legacyDe]. No match leaves the raw text untouched
/// (pass-through, i18n-design.md §5).
class MealResultOffNote {
  const MealResultOffNote({
    required this.barcode,
    this.brand,
    this.package,
    this.serving,
  });

  /// Prefix of the persisted value — short and neutral so it lives in the same
  /// column as the [MealResultPortionNote] markers.
  static const String _prefix = 'offProductNote:';

  final String barcode;
  final String? brand;

  /// Package size per OFF (`quantity`), e.g. `'390 g'`.
  final String? package;

  /// Serving size per OFF (`serving_size`), e.g. `'100 g'`.
  final String? serving;

  /// The language-neutral value for `portionNotes`.
  String encode() {
    final werte = <String, String>{
      'barcode': barcode,
      if (brand != null) 'brand': brand!,
      if (package != null) 'package': package!,
      if (serving != null) 'serving': serving!,
    };
    return '$_prefix${jsonEncode(werte)}';
  }

  /// Display text in the language of [l10n].
  String text(AppLocalizations l10n) => <String>[
    l10n.mealNotesOffSource(barcode),
    if (brand != null) l10n.mealNotesOffBrand(brand!),
    if (package != null) l10n.mealNotesOffPackage(package!),
    if (serving != null) l10n.mealNotesOffServing(serving!),
    l10n.mealNotesOffDatabase,
    l10n.mealNotesAdjustWeight,
  ].join(' ');

  /// Maps a raw persisted value: new encoding or legacy German paragraph.
  /// Anything else -> `null` (pass-through).
  static MealResultOffNote? resolve(String raw) => raw.startsWith(_prefix)
      ? _fromJson(raw.substring(_prefix.length))
      : _fromLegacyDe(raw);

  /// A corrupted marker must not lose the row: the caller then shows the raw
  /// value, as with any unknown text.
  static Object? _jsonOderNull(String rohesJson) {
    try {
      return jsonDecode(rohesJson);
    } on FormatException {
      return null;
    }
  }

  static MealResultOffNote? _fromJson(String rohesJson) {
    final gelesen = _jsonOderNull(rohesJson);
    if (gelesen is! Map) return null;
    final barcode = gelesen['barcode'];
    // A missing key disqualifies the marker; an EMPTY barcode does not — the
    // product search returns hits without `code`.
    if (barcode == null) return null;
    return MealResultOffNote(
      barcode: barcode.toString().trim(),
      brand: _nichtLeer(gelesen['brand']),
      package: _nichtLeer(gelesen['package']),
      serving: _nichtLeer(gelesen['serving']),
    );
  }

  /// Pattern of the legacy German paragraph. Compatibility DATA, not UI text:
  /// the wording must never change again, or legacy rows lose their
  /// translation. The three middle groups are optional because
  /// `fromOpenFoodFacts` only ever wrote them when the field was present.
  static final RegExp _legacyDe = RegExp(
    r'^OpenFoodFacts Barcode (.+?)\.'
    r'(?: Marke: (.+?)\.)?'
    r'(?: Packung: (.+?)\.)?'
    r'(?: Portion laut Datenbank: (.+?)\.)?'
    r' Nährwerte kommen aus der Produktdatenbank, nicht aus einer Foto-Schätzung\.'
    r' Du kannst das gegessene Gewicht weiter anpassen\.$',
  );

  static MealResultOffNote? _fromLegacyDe(String raw) {
    final treffer = _legacyDe.firstMatch(raw);
    if (treffer == null) return null;
    final barcode = _nichtLeer(treffer.group(1));
    if (barcode == null) return null;
    return MealResultOffNote(
      barcode: barcode,
      brand: _nichtLeer(treffer.group(2)),
      package: _nichtLeer(treffer.group(3)),
      serving: _nichtLeer(treffer.group(4)),
    );
  }

  static String? _nichtLeer(Object? wert) {
    final wertText = wert?.toString().trim();
    return wertText == null || wertText.isEmpty ? null : wertText;
  }
}

enum _AdjustmentKind { grams, items, itemsWithoutMacros }

/// The notes [MealAnalysisResult.adjustedToGrams] and
/// [MealAnalysisResult.adjustedToItems] write into `portionNotes`.
///
/// Persisted as the finished German sentence, because installed older builds
/// render `portionNotes` verbatim and a neutral marker would reach them as
/// raw code. The display resolves the sentence instead ([resolve], [text]).
/// [encode] and the patterns are compatibility DATA: their wording must never
/// change, or stored rows lose their translation. Under [deL10n], [text]
/// reproduces the stored sentence byte for byte.
class MealResultAdjustmentNote {
  const MealResultAdjustmentNote._(this._kind, {this.grams, this.kcalPer100G});

  /// Portion rescaled to [grams]; [kcalPer100G] when a density was known.
  factory MealResultAdjustmentNote.grams(int grams, {int? kcalPer100G}) =>
      MealResultAdjustmentNote._(
        _AdjustmentKind.grams,
        grams: '$grams',
        kcalPer100G: kcalPer100G == null ? null : '$kcalPer100G',
      );

  /// Components confirmed or changed; without [macrosKnown] the macros could
  /// not be derived from the new composition.
  factory MealResultAdjustmentNote.items({required bool macrosKnown}) =>
      MealResultAdjustmentNote._(
        macrosKnown
            ? _AdjustmentKind.items
            : _AdjustmentKind.itemsWithoutMacros,
      );

  final _AdjustmentKind _kind;

  /// Digits exactly as stored, so rendering never re-formats them.
  final String? grams;
  final String? kcalPer100G;

  static const String _itemsDe =
      'Einzelne Bestandteile wurden manuell bestätigt oder angepasst. '
      'Gesamtwerte wurden aus der Summe der Positionen neu berechnet.';
  static const String _itemsWithoutMacrosDe =
      'Einzelne Bestandteile wurden manuell bestätigt oder angepasst. '
      'Kalorien und Gramm wurden aus der Summe der Positionen neu berechnet. '
      'Die Makro-Nährwerte lassen sich aus der geänderten Zusammensetzung '
      'nicht mehr ableiten und werden deshalb nicht ausgewiesen.';
  static final RegExp _gramsDe = RegExp(
    r'^Manuell angepasst: (\d+) g statt der ursprünglichen Portion\.'
    r'(?: Kalorien neu berechnet mit (\d+) kcal pro 100 g\.)?$',
  );

  /// The persisted value.
  String encode() => switch (_kind) {
    _AdjustmentKind.grams =>
      'Manuell angepasst: $grams g statt der ursprünglichen Portion.'
          '${kcalPer100G == null ? '' : ' Kalorien neu berechnet mit $kcalPer100G kcal pro 100 g.'}',
    _AdjustmentKind.items => _itemsDe,
    _AdjustmentKind.itemsWithoutMacros => _itemsWithoutMacrosDe,
  };

  /// Display text in the language of [l10n].
  String text(AppLocalizations l10n) => switch (_kind) {
    _AdjustmentKind.grams => kcalPer100G == null
        ? l10n.foodAdjustedGramsNote(grams!)
        : l10n.foodAdjustedGramsDensityNote(grams!, kcalPer100G!),
    _AdjustmentKind.items => l10n.foodAdjustedItemsNote,
    _AdjustmentKind.itemsWithoutMacros => l10n.foodAdjustedItemsNoMacrosNote,
  };

  /// Maps a raw persisted `portionNotes` to an adjustment note, or `null` for
  /// anything else (pass-through).
  static MealResultAdjustmentNote? resolve(String raw) {
    if (raw == _itemsDe) {
      return const MealResultAdjustmentNote._(_AdjustmentKind.items);
    }
    if (raw == _itemsWithoutMacrosDe) {
      return const MealResultAdjustmentNote._(
        _AdjustmentKind.itemsWithoutMacros,
      );
    }
    final match = _gramsDe.firstMatch(raw);
    if (match == null) return null;
    return MealResultAdjustmentNote._(
      _AdjustmentKind.grams,
      grams: match.group(1),
      kcalPer100G: match.group(2),
    );
  }
}

/// The note `FitnessRecipe.toMealResultForServings` writes into
/// `portionNotes`: `<portion> · <description> <hint>`, composed in the
/// language active when the meal was logged.
///
/// Only its placeholder parts resolve: the portion fallback or servings
/// count, the own-recipe description and the self-created hint. Recipe text
/// stays in its logging language like every other logged content. The result
/// equals what the writer produces in the display language.
abstract final class MealResultRecipeNote {
  static String resolve(String raw, AppLocalizations l10n) {
    for (final source in <AppLocalizations>[deL10n, enL10n]) {
      final resolved = _resolveFrom(raw, source, l10n);
      if (resolved != null) return resolved;
    }
    return raw;
  }

  static String? _resolveFrom(
    String raw,
    AppLocalizations source,
    AppLocalizations l10n,
  ) {
    var text = raw;
    var matched = false;
    final portion = '${source.foodPortionFallback} · ';
    final servings = _servingsPrefix(source).firstMatch(text);
    if (text.startsWith(portion)) {
      text = '${l10n.foodPortionFallback} · ${text.substring(portion.length)}';
      matched = true;
    } else if (servings != null) {
      final number = servings[1] ?? '1';
      final count = number.replaceAll(
        RegExp('[.,]'),
        l10n.localeName == 'de' ? ',' : '.',
      );
      final value = double.parse(number.replaceAll(',', '.'));
      text =
          '${l10n.recipeCalcServingsCount(value, count)} · '
          '${text.substring(servings.end)}';
      matched = true;
    }
    final placeholders =
        ' · ${source.recipesOwnTitle} ${source.recipesSelfCreatedHint}';
    final hint = ' ${source.recipesSelfCreatedHint}';
    if (text.endsWith(placeholders)) {
      text =
          '${text.substring(0, text.length - placeholders.length)} · '
          '${l10n.recipesOwnTitle} ${l10n.recipesSelfCreatedHint}';
      matched = true;
    } else if (text.endsWith(hint)) {
      text =
          '${text.substring(0, text.length - hint.length)} '
          '${l10n.recipesSelfCreatedHint}';
      matched = true;
    }
    return matched ? text : null;
  }

  /// The servings count a logged recipe note starts with, in either
  /// language, or null: what rows logged before [MealAnalysisResult.servings]
  /// existed still say about their amount.
  static double? servingsOf(String raw) {
    for (final source in <AppLocalizations>[deL10n, enL10n]) {
      final match = _servingsPrefix(source).firstMatch(raw);
      if (match == null) continue;
      final count = double.tryParse((match[1] ?? '1').replaceAll(',', '.'));
      return count != null && count > 0 ? count : null;
    }
    return null;
  }

  /// [raw] with its servings count set to [servings], in the language it
  /// was written in; any other note stays as it is.
  static String withServings(String raw, double servings) {
    for (final source in <AppLocalizations>[deL10n, enL10n]) {
      final match = _servingsPrefix(source).firstMatch(raw);
      if (match == null) continue;
      final count = (servings == servings.roundToDouble()
              ? '${servings.round()}'
              : '$servings')
          .replaceAll('.', source.localeName == 'de' ? ',' : '.');
      return '${source.recipeCalcServingsCount(servings, count)} · '
          '${raw.substring(match.end)}';
    }
    return raw;
  }

  /// `<count> Portionen · ` / `<count> servings · ` from the ARB template, or
  /// its singular (no group 1). Notes logged before the singular existed read
  /// `1 Portionen` / `1 servings` and match the plural. The German singular
  /// equals [AppLocalizations.foodPortionFallback] and resolves as that.
  static RegExp _servingsPrefix(AppLocalizations source) {
    final parts = source.recipeCalcServingsCount(2, '\u0000').split('\u0000');
    final one = source.recipeCalcServingsCount(1, '1');
    return RegExp(
      '^(?:${RegExp.escape(parts.first)}(\\d+(?:[.,]\\d+)?)'
      '${RegExp.escape(parts.last)}|${RegExp.escape(one)}) · ',
    );
  }
}

const Set<String> _productImageHosts = {
  'images.openfoodfacts.org',
  'static.openfoodfacts.org',
};

/// [raw] as a product photo address the app may load, else null: https on an
/// Open Food Facts image host, no user info or port, at most 512 characters.
/// Payloads sync between devices, so a stored address is checked again on
/// read rather than trusted.
String? sanitizeProductImageUrl(Object? raw) {
  if (raw is! String) return null;
  final text = raw.trim();
  if (text.isEmpty || text.length > 512) return null;
  final uri = Uri.tryParse(text);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      !_productImageHosts.contains(uri.host)) {
    return null;
  }
  return text;
}

/// A list of individually valid portions can exceed a diary row's limits.
/// Check before the model clamps these totals for storage.
enum MealTotalOverflow {
  grams,
  calories,
  macros;

  static MealTotalOverflow? check(Iterable<MealComponent> items) {
    var weight = 0;
    var energy = 0;
    var protein = 0.0;
    var carbs = 0.0;
    var fat = 0.0;
    for (final item in items) {
      weight += item.grams;
      energy += item.caloriesKcal;
      protein += item.proteinG ?? 0;
      carbs += item.carbsG ?? 0;
      fat += item.fatG ?? 0;
    }
    if (!isValidMealEstimatedG(weight)) return grams;
    return forPortion(kcal: energy, macrosG: [protein, carbs, fat]);
  }

  static MealTotalOverflow? forPortion({
    required int kcal,
    required Iterable<double> macrosG,
  }) {
    if (!isValidMealCaloriesKcal(kcal)) return calories;
    if (!macrosG.every(isValidMealMacroG)) return macros;
    return null;
  }

  String hint(AppLocalizations l10n) => switch (this) {
    grams => l10n.foodPortionRangeHint(
      PlausibilityLimits.portionGramsMin,
      LoggedMealLimits.estimatedGMax,
    ),
    calories => l10n.foodAddItemCaloriesRangeHint(
      LoggedMealLimits.caloriesKcalMin,
      LoggedMealLimits.caloriesKcalMax,
    ),
    macros => l10n.foodMacroRangeHint,
  };
}

class MealAnalysisResult {
  const MealAnalysisResult({
    required this.mealName,
    required this.caloriesKcal,
    required this.estimatedGrams,
    required this.kcalPer100G,
    required this.protein,
    required this.carbs,
    required this.fat,
    required this.confidence,
    required this.portionNotes,
    this.items = const [],
    this.isAdjusted = false,
    this.sourceLabel = _MealResultSourceCodes.aiEstimate,
    this.barcode,
    this.brand,
    this.explicitZeroKcal = false,
    this.imageUrl,
    this.proteinPer100G,
    this.carbsPer100G,
    this.fatPer100G,
    this.servings,
  });

  final String mealName;
  final int caloriesKcal;
  final int estimatedGrams;
  final double kcalPer100G;
  final String protein;
  final String carbs;
  final String fat;

  /// RAW confidence value as persisted — see [MealResultConfidence]. Always
  /// render via [resolvedConfidence].
  final String confidence;

  /// RAW note text as persisted: a fallback marker from `fromEdgeFunction`
  /// ([MealResultPortionNote]), the encoded OFF product note
  /// ([MealResultOffNote]), real model free text (`explanation`), a German
  /// adjustment sentence ([MealResultAdjustmentNote]) or a logged recipe's
  /// note ([MealResultRecipeNote]). Render via [resolvedPortionNotes].
  final String portionNotes;
  final List<MealComponent> items;
  final bool isAdjusted;

  /// RAW origin value as persisted — a neutral [MealResultSource.code] for new
  /// rows, the legacy German value for old ones, and any other string stays
  /// untouched. Always render via [resolvedSourceLabel], never this field.
  final String sourceLabel;
  final String? barcode;
  final String? brand;

  /// `true` when the 0 in [caloriesKcal]/[kcalPer100G] is a MEASUREMENT (water,
  /// zero drink — see [offMeldetExplizitNullKcal], or a product serving too
  /// small to reach 1 kcal) and not the "unknown" sentinel. Only with this
  /// marker do the UI log guards let a 0 through.
  /// Persisted in the payload; legacy rows read `false` and stay blocked.
  final bool explicitZeroKcal;

  /// The product photo of an Open Food Facts product, already checked by
  /// [sanitizeProductImageUrl]; null for scans, recipes and manual entries.
  final String? imageUrl;

  /// Macros per 100 g where a label states them (a product, the manual
  /// form), else null. [adjustedToGrams] scales from these instead of from
  /// the rounded macro text: a stored 10 g splash of milk ("0,3 g" protein)
  /// otherwise gave 7,5 g at 250 g instead of the label's 8,5 g. Each counts
  /// only while it reproduces its text, see [checkedMacroPer100G].
  final double? proteinPer100G;
  final double? carbsPer100G;
  final double? fatPer100G;

  /// How many servings the entry stands for, where it was logged by
  /// servings (a recipe, a quick entry changed in the edit sheet); null
  /// elsewhere. Read [effectiveServings].
  final double? servings;

  /// Servings of this entry: [servings], else the count an older recipe
  /// note names ([MealResultRecipeNote.servingsOf]), else 1.
  double get effectiveServings {
    final stored = servings;
    if (stored != null) return stored;
    if (MealResultSource.resolve(sourceLabel) == MealResultSource.recipe) {
      return MealResultRecipeNote.servingsOf(portionNotes) ?? 1;
    }
    return 1;
  }

  /// "1 Portion", "1,5 Portionen": the amount of an entry without a weight.
  String servingsLabel(AppLocalizations l10n) {
    final count = effectiveServings;
    return l10n.foodServingsCount(
      count,
      NumberFormat('0.##', l10n.localeName).format(count),
    );
  }

  /// This entry at [next] servings: calories, macros and components scale
  /// from the current [effectiveServings]; density, origin and photo stay.
  /// Callers scale from the logged entry, not a stepped one, so stepping
  /// back and forth never drifts by rounding.
  MealAnalysisResult withServings(double next) {
    final factor = next / effectiveServings;
    return MealAnalysisResult(
      mealName: mealName,
      caloriesKcal: clampMealCaloriesKcal(caloriesKcal * factor),
      estimatedGrams: estimatedGrams > 0
          ? clampMealEstimatedG(estimatedGrams * factor)
          : estimatedGrams,
      kcalPer100G: kcalPer100G,
      protein: _scaleMacroText(protein, factor),
      carbs: _scaleMacroText(carbs, factor),
      fat: _scaleMacroText(fat, factor),
      confidence: confidence,
      portionNotes: MealResultRecipeNote.withServings(portionNotes, next),
      items: [for (final item in items) item.scaledBy(factor)],
      isAdjusted: isAdjusted,
      sourceLabel: sourceLabel,
      barcode: barcode,
      brand: brand,
      explicitZeroKcal: explicitZeroKcal,
      imageUrl: imageUrl,
      proteinPer100G: proteinPer100G,
      carbsPer100G: carbsPer100G,
      fatPer100G: fatPer100G,
      servings: next,
    );
  }

  /// This result under the user's own [name] (a renamed scan).
  MealAnalysisResult withMealName(String name) => MealAnalysisResult(
    mealName: clampMealName(name, fallback: mealName),
    caloriesKcal: caloriesKcal,
    estimatedGrams: estimatedGrams,
    kcalPer100G: kcalPer100G,
    protein: protein,
    carbs: carbs,
    fat: fat,
    confidence: confidence,
    portionNotes: portionNotes,
    items: items,
    isAdjusted: isAdjusted,
    sourceLabel: sourceLabel,
    barcode: barcode,
    brand: brand,
    explicitZeroKcal: explicitZeroKcal,
    imageUrl: imageUrl,
    proteinPer100G: proteinPer100G,
    carbsPer100G: carbsPer100G,
    fatPer100G: fatPer100G,
    servings: servings,
  );

  /// This result with another photo (null removes it).
  MealAnalysisResult withImageUrl(String? url) => MealAnalysisResult(
    mealName: mealName,
    caloriesKcal: caloriesKcal,
    estimatedGrams: estimatedGrams,
    kcalPer100G: kcalPer100G,
    protein: protein,
    carbs: carbs,
    fat: fat,
    confidence: confidence,
    portionNotes: portionNotes,
    items: items,
    isAdjusted: isAdjusted,
    sourceLabel: sourceLabel,
    barcode: barcode,
    brand: brand,
    explicitZeroKcal: explicitZeroKcal,
    imageUrl: sanitizeProductImageUrl(url),
    proteinPer100G: proteinPer100G,
    carbsPer100G: carbsPer100G,
    fatPer100G: fatPer100G,
    servings: servings,
  );

  /// Origin value in the language of [l10n]. Known raw values resolve via
  /// [MealResultSource]; unknown ones are shown unchanged (pass-through).
  String resolvedSourceLabel(AppLocalizations l10n) {
    if (isOwnProduct) return l10n.foodOwnProductSource;
    final source = MealResultSource.resolve(sourceLabel);
    return source == null ? sourceLabel : source.label(l10n);
  }

  /// A product the user entered by hand for a barcode the database did not
  /// know (E5). Stays `manual` on the wire, so older builds read it too.
  bool get isOwnProduct =>
      MealResultSource.resolve(sourceLabel) == MealResultSource.manual &&
      (barcode?.isNotEmpty ?? false);

  /// Totals typed without a weight ([MealAnalysisResult.quickEntry], E4).
  /// The per-100 g form always stores at least 1 g.
  bool get isQuickEntry =>
      MealResultSource.resolve(sourceLabel) == MealResultSource.manual &&
      estimatedGrams <= 0;

  /// No weight to rescale from: a recipe logged by servings or a quick
  /// entry. Gram adjustments keep the snapshot instead of turning its
  /// calories into the 0 sentinel.
  bool get hasNoPortionWeight => isRecipeWithoutCookedWeight || isQuickEntry;

  /// Portion label in the language of [l10n]. Unlike [sourceLabel] this text is
  /// never persisted (only [estimatedGrams] is), so there is no legacy-row
  /// compatibility question.
  String resolvedPortionLabel(AppLocalizations l10n) =>
      l10n.foodPortionEstimated(estimatedGrams);

  /// Confidence level in the language of [l10n]. Known raw values resolve via
  /// [MealResultConfidence]; unknown ones are shown unchanged.
  String resolvedConfidence(AppLocalizations l10n) {
    final level = MealResultConfidence.resolve(confidence);
    return level == null ? confidence : level.label(l10n);
  }

  /// Scan/adjustment note in the language of [l10n]. Resolves the fallback
  /// markers ([MealResultPortionNote]), the OFF product note
  /// ([MealResultOffNote], legacy German rows included) and the adjustment
  /// sentences ([MealResultAdjustmentNote]); model free text stays unchanged
  /// (pass-through).
  String resolvedPortionNotes(AppLocalizations l10n) =>
      resolvePortionNotes(portionNotes, l10n, sourceLabel: sourceLabel);

  /// [resolvedPortionNotes] for a raw stored value, e.g. an export field.
  /// [sourceLabel] enables the logged-recipe note ([MealResultRecipeNote]).
  static String resolvePortionNotes(
    String raw,
    AppLocalizations l10n, {
    String? sourceLabel,
  }) {
    final note = MealResultPortionNote.resolve(raw);
    if (note != null) return note.text(l10n);
    final offNote = MealResultOffNote.resolve(raw);
    if (offNote != null) return offNote.text(l10n);
    final adjustment = MealResultAdjustmentNote.resolve(raw);
    if (adjustment != null) return adjustment.text(l10n);
    return sourceLabel != null &&
            MealResultSource.resolve(sourceLabel) == MealResultSource.recipe
        ? MealResultRecipeNote.resolve(raw, l10n)
        : raw;
  }

  /// Meal name in the language of [l10n]. Only the persisted fallbacks of
  /// [PersistedLabels] resolve; model names, product names and user input
  /// pass through unchanged.
  String resolvedMealName(AppLocalizations l10n) =>
      resolveMealName(mealName, l10n, barcode: barcode, sourceLabel: sourceLabel);

  /// [resolvedMealName] for raw stored values, e.g. an export field.
  static String resolveMealName(
    String name,
    AppLocalizations l10n, {
    String? barcode,
    String? sourceLabel,
  }) {
    if (name == PersistedLabels.unknownMealName) {
      return l10n.foodUnknownMealName;
    }
    if (name == PersistedLabels.mealNameFallback) {
      return l10n.foodMealNameFallback;
    }
    // A recipe logs its title; only the recipe fallback title is ours.
    if (name == PersistedLabels.ownRecipeTitle &&
        sourceLabel != null &&
        MealResultSource.resolve(sourceLabel) == MealResultSource.recipe) {
      return l10n.recipesOwnTitle;
    }
    if (name == PersistedLabels.quickEntryName &&
        sourceLabel != null &&
        MealResultSource.resolve(sourceLabel) == MealResultSource.manual) {
      return l10n.foodQuickDefaultName;
    }
    return PersistedLabels.resolveProductName(name, barcode, l10n) ?? name;
  }

  /// Display name of one of [items] (or of [asSingleComponent], which the
  /// components sheet builds from the meal itself).
  String resolvedItemName(MealComponent item, AppLocalizations l10n) =>
      resolveItemName(
        item.name,
        l10n,
        mealName: mealName,
        barcode: barcode,
        sourceLabel: sourceLabel,
      );

  /// [resolvedItemName] for raw stored values, e.g. an export field.
  static String resolveItemName(
    String name,
    AppLocalizations l10n, {
    String? mealName,
    String? barcode,
    String? sourceLabel,
  }) {
    if (name == PersistedLabels.ingredientNameFallback) {
      return l10n.foodIngredientFallbackName;
    }
    return name == mealName
        ? resolveMealName(name, l10n, barcode: barcode, sourceLabel: sourceLabel)
        : name;
  }

  /// Macro texts with the decimal separator of [l10n]; see
  /// [PersistedLabels.macroText].
  String resolvedProtein(AppLocalizations l10n) =>
      PersistedLabels.macroText(protein, l10n);
  String resolvedCarbs(AppLocalizations l10n) =>
      PersistedLabels.macroText(carbs, l10n);
  String resolvedFat(AppLocalizations l10n) =>
      PersistedLabels.macroText(fat, l10n);

  /// Deliberately **not** via [effectiveKcalPer100G]: `0 kcal / 100 g` is valid
  /// in Open Food Facts (water, tea) but means "unknown" from the scan
  /// function, and the non-nullable `kcalPer100G` cannot tell them apart. This
  /// label stays purely formatting.
  String get kcalPer100Label => '${kcalPer100G.round()} kcal / 100 g';

  bool get hasItemizedBreakdown => items.isNotEmpty;

  /// Recipe portions have measured nutrition but no inferred cooked yield.
  bool get isRecipeWithoutCookedWeight =>
      MealResultSource.resolve(sourceLabel) == MealResultSource.recipe &&
      estimatedGrams <= 0 && effectiveKcalPer100G == null;

  /// kcal/100 g if the value is usable, else `null`.
  ///
  /// See [MealComponent.effectiveKcalPer100G]: `0` is the server's sentinel for
  /// unparseable or negative model values, and anything above 900 is physically
  /// impossible. Both mean "missing".
  double? get effectiveKcalPer100G {
    if (!kcalPer100G.isFinite || kcalPer100G <= 0) {
      return null;
    }
    return isPlausibleKcalPer100G(kcalPer100G) ? kcalPer100G : null;
  }

  /// The meal as a single component — the same synthesis the components sheet
  /// does when the model returned no items. Baseline for [adjustedToItems].
  MealComponent get asSingleComponent => MealComponent(
    name: mealName,
    grams: estimatedGrams,
    caloriesKcal: caloriesKcal,
    kcalPer100G: kcalPer100G,
  );

  /// Validate a resized portion before [adjustedToGrams] caps its totals.
  /// Scale from the same label values or rounded text as the saved meal.
  MealTotalOverflow? portionOverflowAt(int grams) {
    if (hasNoPortionWeight || grams == estimatedGrams) return null;
    final factor = estimatedGrams <= 0 ? 1.0 : grams / estimatedGrams;
    double scaled(String text, double? label) {
      final per100G = checkedMacroPer100G(text, estimatedGrams, label);
      if (per100G != null) return per100G * grams / 100;
      return (_macroNumber(text)?.$2 ?? 0) * factor;
    }

    return MealTotalOverflow.forPortion(
      kcal: asSingleComponent.previewAtGrams(grams).caloriesKcal,
      macrosG: [
        scaled(protein, proteinPer100G),
        scaled(carbs, carbsPer100G),
        scaled(fat, fatPer100G),
      ],
    );
  }

  /// Rescales the meal to [grams].
  ///
  /// **`caloriesKcal` is authoritative, not `kcalPer100G`** — the calorie count
  /// is what the user sees and confirms; the density is a side field the server
  /// clamps independently. Invariant:
  /// `adjustedToGrams(estimatedGrams).caloriesKcal == caloriesKcal`.
  ///
  /// The density becomes the reference only when calories and grams yield
  /// nothing (source portion 0 g or 0 kcal), or when it reproduces the
  /// calories and so only adds the precision rounding took away (a product's
  /// 1 g serving); see [densityScalesPortion].
  MealAnalysisResult adjustedToGrams(int grams) {
    // Without a cooked mass/density there is no conversion factor. Retain the
    // snapshot instead of replacing its measured calories with the 0 sentinel.
    if (hasNoPortionWeight) return this;
    final zielGramm = clampPortionGrams(grams);
    final dichte = effectiveKcalPer100G;
    final ausDichte = densityScalesPortion(
      dichte,
      estimatedGrams,
      caloriesKcal,
    );
    final int neueKcal;
    if (ausDichte) {
      neueKcal = clampMealCaloriesKcal(dichte! * zielGramm / 100);
    } else if (estimatedGrams > 0 && caloriesKcal > 0) {
      neueKcal = clampMealCaloriesKcal(
        caloriesKcal * zielGramm / estimatedGrams,
      );
    } else {
      neueKcal = 0;
    }
    // A density that carried the scaling stays as it is: re-deriving it from
    // the rounded calories would drift with every further adjustment.
    final neueDichte = ausDichte
        ? dichte!
        : neueKcal > 0
        ? clampKcalPer100G(neueKcal * 100 / zielGramm)
        : (dichte ?? 0);
    final factor = estimatedGrams <= 0 ? 1.0 : zielGramm / estimatedGrams;
    // The label's macros, like its density, are not re-derived from rounded
    // text; without them the text scales as before.
    final protein100 = checkedMacroPer100G(
      protein,
      estimatedGrams,
      proteinPer100G,
    );
    final carbs100 = checkedMacroPer100G(carbs, estimatedGrams, carbsPer100G);
    final fat100 = checkedMacroPer100G(fat, estimatedGrams, fatPer100G);
    String macro(String text, double? per100G) => per100G == null
        ? _scaleMacroText(text, factor)
        : macroForGrams(per100G, zielGramm);
    final adjustedItems = hasItemizedBreakdown
        ? items
              .map(
                (item) => item.grams <= 0
                    ? item.scaledBy(factor)
                    : item.adjustedToGrams((item.grams * factor).round()),
              )
              .toList(growable: false)
        : items;

    return MealAnalysisResult(
      mealName: mealName,
      caloriesKcal: neueKcal,
      estimatedGrams: zielGramm,
      kcalPer100G: neueDichte,
      protein: macro(protein, protein100),
      carbs: macro(carbs, carbs100),
      fat: macro(fat, fat100),
      confidence: confidence,
      portionNotes: MealResultAdjustmentNote.grams(
        zielGramm,
        kcalPer100G: neueDichte > 0 ? neueDichte.round() : null,
      ).encode(),
      items: adjustedItems,
      isAdjusted: true,
      sourceLabel: sourceLabel,
      barcode: barcode,
      brand: brand,
      // A tiny portion of a known food can round to zero. A legacy zero
      // without a measurement still stays blocked.
      explicitZeroKcal: neueKcal == 0 &&
          (explicitZeroKcal || (ausDichte && caloriesKcal > 0)),
      imageUrl: imageUrl,
      proteinPer100G: protein100,
      carbsPer100G: carbs100,
      fatPer100G: fat100,
    );
  }

  /// Only the synthesized single component, resized. A replacement with
  /// its own macros is a real component even if its name and kcal match.
  int? weightOnlyGrams(List<MealComponent> adjusted) {
    if (hasItemizedBreakdown || adjusted.length != 1) return null;
    final single = adjusted.single;
    final rescaled = asSingleComponent.adjustedToGrams(single.grams);
    if (single.name != rescaled.name ||
        single.grams != rescaled.grams ||
        single.caloriesKcal != rescaled.caloriesKcal ||
        single.proteinG != rescaled.proteinG ||
        single.carbsG != rescaled.carbsG ||
        single.fatG != rescaled.fatG) {
      return null;
    }
    return single.grams;
  }

  /// An editor can scale meal-level macros even if its components have
  /// none. Validate the same source the weight or item adjustment will use.
  MealTotalOverflow? adjustmentOverflow(List<MealComponent> adjustedItems) {
    final overflow = MealTotalOverflow.check(adjustedItems);
    if (overflow != null || adjustedItems.every((item) => item.hasMacros)) {
      return overflow;
    }
    final grams = weightOnlyGrams(adjustedItems);
    if (grams != null) return portionOverflowAt(grams);
    final factor = _uniformFactor(
      adjustedItems,
      items.isEmpty ? [asSingleComponent] : items,
    );
    if (factor == null) return null;
    for (final text in [protein, carbs, fat]) {
      final value = _macroNumber(text)?.$2;
      if (value != null && !isValidMealMacroG(value * factor)) {
        return MealTotalOverflow.macros;
      }
    }
    return null;
  }

  /// Takes over the components the user confirmed.
  ///
  /// Calories and grams come from the item sum. Macros must NOT be scaled by
  /// mass ratio (docs/REVIEW-2026-08-08.md, B8): adding 20 g of olive oil moves
  /// mass by 5 % but fat by 160 %. Three cases, in order:
  ///
  /// 1. **All items carry macros** — sum exactly.
  /// 2. **Uniform rescale only** (same items, same order, same gram factor;
  ///    factor 1.0 = confirmed unchanged) — mass scaling is correct here.
  /// 3. **Otherwise** the macros are **unknown**. A wrong number that looks
  ///    precise is worse than a missing one.
  ///
  /// A fresh description resolves missing macros per line. Its candidate
  /// choices can replace any food even when names and weights match.
  MealAnalysisResult adjustedToItems(
    List<MealComponent> adjustedItems, {
    bool allowMacroRescale = true,
  }) {
    final totalGrams = clampMealEstimatedG(
      adjustedItems.fold<int>(0, (sum, item) => sum + item.grams),
    );
    final totalKcal = clampMealCaloriesKcal(
      adjustedItems.fold<int>(0, (sum, item) => sum + item.caloriesKcal),
    );

    final summe = _macrosFromItems(adjustedItems);
    final basis = items.isNotEmpty ? items : <MealComponent>[asSingleComponent];
    final gleichmaessigerFaktor = allowMacroRescale && summe == null
        ? _uniformFactor(adjustedItems, basis)
        : null;
    final bool makrosUnbekannt = summe == null && gleichmaessigerFaktor == null;

    String makro(String bisher, double? ausSumme) {
      if (ausSumme != null) return _formatMacroG(ausSumme);
      if (gleichmaessigerFaktor != null) {
        return _scaleMacroText(bisher, gleichmaessigerFaktor);
      }
      return _makroUnbekannt;
    }

    return MealAnalysisResult(
      mealName: mealName,
      caloriesKcal: totalKcal,
      estimatedGrams: totalGrams,
      kcalPer100G: totalGrams > 0
          ? clampKcalPer100G(totalKcal * 100 / totalGrams)
          : kcalPer100G,
      protein: makro(protein, summe?.protein),
      carbs: makro(carbs, summe?.carbs),
      fat: makro(fat, summe?.fat),
      confidence: confidence,
      portionNotes: MealResultAdjustmentNote.items(
        macrosKnown: !makrosUnbekannt,
      ).encode(),
      items: adjustedItems,
      isAdjusted: true,
      sourceLabel: sourceLabel,
      barcode: barcode,
      brand: brand,
      explicitZeroKcal: explicitZeroKcal,
      imageUrl: imageUrl,
      servings: servings,
    );
  }

  /// Parses the `analyze-meal` function response.
  ///
  /// The function always returns every key, but the value may be a number, `0`
  /// (the clamp sentinel for unparseable and negative inputs) or `null`. All
  /// three must lead to the same result, so `<= 0` means "missing" everywhere,
  /// not just `== null`.
  factory MealAnalysisResult.fromEdgeFunction(Map<String, dynamic> json) {
    final mealName = clampMealName(
      json['mealName']?.toString() ?? PersistedLabels.unknownMealName,
    );
    final items = _readItems(json);
    final itemCalories = items.fold<int>(
      0,
      (sum, item) => sum + item.caloriesKcal,
    );
    final itemGrams = items.fold<int>(0, (sum, item) => sum + item.grams);
    final calories =
        _readPositiveInt(json, const [
          'caloriesKcal',
          'kcal',
          'calories',
          'estimatedCaloriesKcal',
        ]) ??
        (itemCalories > 0 ? itemCalories : 0);
    // Only a real model value counts as a known portion; the 150 g below is a
    // default and must never serve as the reference for a derived density.
    //
    // Order: explicit model value, then the ITEM SUM (structured numbers),
    // and only last the explanation text — and that only when it carries
    // EXACTLY ONE gram figure. The prompt asks for a size rationale that
    // typically names several ('120 g pasta with 80 g sauce'), where the first
    // one is not the total weight.
    final gemesseneGramm =
        _readPositiveInt(json, const [
          'estimatedGrams',
          'portionGrams',
          'grams',
          'weightG',
          'estimatedWeightG',
        ]) ??
        (itemGrams > 0 ? itemGrams : null) ??
        _unambiguousGramsFromText(json['explanation']?.toString());
    final estimatedGrams = gemesseneGramm ?? 150;
    // Fallback chain, in this order on purpose:
    //   1. the explicit, plausible model density
    //   2. derivation from the two authoritative numbers of THIS photo
    //   3. the name-based reference table — knows only a handful of raw foods
    //      and nothing about preparation, so it is the weakest source
    //   4. derivation using the default portion
    final kcalPer100G =
        _readPlausibleDouble(json, const [
          'kcalPer100G',
          'caloriesPer100G',
          'caloriesPer100g',
          'kcalPer100g',
        ]) ??
        ((gemesseneGramm != null && gemesseneGramm > 0 && calories > 0)
            ? calories * 100 / gemesseneGramm
            : null) ??
        _knownKcalPer100G(mealName) ??
        ((estimatedGrams > 0 && calories > 0)
            ? calories * 100 / estimatedGrams
            : 0.0);
    // The chain ends in 0, not an invented density: 0 without explicitZeroKcal
    // is this model's "unknown" form, and the log guards block it with a hint
    // instead of storing a made-up number.
    final protein = json['proteinG'];
    final carbs = json['carbsG'];
    final fat = json['fatG'];
    // Missing/empty confidence is not "medium" — it is no statement at all.
    final confidence = json['confidence']?.toString();
    final dichte = clampKcalPer100G(kcalPer100G);
    // Total calories may only be derived from a REALLY MEASURED portion, never
    // from the 150 g default: combined with a name-based reference density that
    // turned a number-free model answer into a loggable figure that looks like
    // a measurement. Without solid numbers it stays 0 (unknown form).
    final resolvedCalories = clampMealCaloriesKcal(
      calories > 0
          ? calories
          : (gemesseneGramm != null
                ? (dichte * gemesseneGramm / 100).round()
                : 0),
    );
    final resolvedGrams = clampMealEstimatedG(
      estimatedGrams > 0 ? estimatedGrams : itemGrams,
    );
    var normalizedItems = itemGrams > 0 || itemCalories > 0
        ? items
        : const <MealComponent>[];

    // If the upstream model returned the meal as a single (or empty) entry
    // but the meal name describes multiple foods, expand it client-side
    // using the local kcal database.
    var autoSplit = false;
    if (normalizedItems.length < 2) {
      final split = autoSplitItems(
        mealName: mealName,
        totalGrams: resolvedGrams,
        totalKcal: resolvedCalories,
      );
      if (split.length >= 2) {
        normalizedItems = split;
        autoSplit = true;
      }
    }
    // `items[]` and `caloriesKcal` arrive unreconciled in the same answer.
    // Without this, merely confirming in the components sheet would replace the
    // total with the item sum — a different meal than the card showed.
    normalizedItems = _itemsMitGesamtKcal(normalizedItems, resolvedCalories);

    return MealAnalysisResult(
      mealName: mealName,
      caloriesKcal: resolvedCalories,
      estimatedGrams: resolvedGrams,
      kcalPer100G: dichte,
      protein: _macroTextFromRaw(protein, portionGrams: gemesseneGramm),
      carbs: _macroTextFromRaw(carbs, portionGrams: gemesseneGramm),
      fat: _macroTextFromRaw(fat, portionGrams: gemesseneGramm),
      confidence: confidence == null || confidence.isEmpty
          ? _MealResultConfidenceCodes.unknown
          : _confidenceCodeFromModel(confidence),
      // The server normalizes a missing explanation to '' (normalize.ts), so
      // empty counts as absent — otherwise the i18n marker never fires and
      // the info sheet shows a blank line (F4-06).
      portionNotes: _nonEmpty(json['explanation']?.toString()) ??
          (autoSplit
              ? MealResultPortionNote.autoSplit.code
              : normalizedItems.isNotEmpty
              ? MealResultPortionNote.itemized.code
              : MealResultPortionNote.plain.code),
      items: normalizedItems,
      sourceLabel: MealResultSource.photoAi.code,
    );
  }

  factory MealAnalysisResult.fromOpenFoodFacts(
    Map<String, dynamic> product,
    String barcode,
  ) {
    final nutriments = product['nutriments'] is Map<String, dynamic>
        ? product['nutriments'] as Map<String, dynamic>
        : <String, dynamic>{};
    // P2-01b: the code is NOT only what the scanner read — it is pinned to
    // EAN-8/EAN-13/UPC-A, but `ProductSearchResult.fromOpenFoodFacts` takes
    // `product['code']` verbatim out of the Meilisearch/OFF index. Past 64
    // chars that breaks `logged_meals.barcode`, past 172 the `favorite_key`
    // built from it. Foreign source, nobody to ask -> clamp (model_limits.dart).
    final code = clampBarcode(barcode) ?? '';
    final productName =
        _firstNonEmptyString(product, const ['product_name', 'generic_name']) ??
        PersistedLabels.productName(code);
    final brand = clampBrand(_firstNonEmptyString(product, const ['brands']));
    final kcalPer100G = _offKcalPer100G(product, nutriments) ?? 0;
    final servingGrams = _offServingGrams(product);
    final calories = clampMealCaloriesKcal(kcalPer100G * servingGrams / 100);
    final protein100 = _offMacroPer100G(nutriments, 'proteins_100g');
    final carbs100 = _offMacroPer100G(nutriments, 'carbohydrates_100g');
    final fat100 = _offMacroPer100G(nutriments, 'fat_100g');
    final quantity = _firstNonEmptyString(product, const ['quantity']);
    final servingSize = _firstNonEmptyString(product, const ['serving_size']);
    // Persisted language-neutral, resolved only at display time: a finished
    // German paragraph in the payload survived every language switch. Under
    // deL10n `MealResultOffNote.text()` yields the same wording as before.
    final hinweis = MealResultOffNote(
      barcode: code,
      brand: brand,
      package: quantity,
      serving: servingSize,
    );

    return MealAnalysisResult(
      mealName: clampMealName(
        brand == null ? productName : '$productName · $brand',
      ),
      caloriesKcal: calories,
      estimatedGrams: servingGrams,
      kcalPer100G: kcalPer100G,
      protein: macroForGrams(protein100, servingGrams),
      carbs: macroForGrams(carbs100, servingGrams),
      fat: macroForGrams(fat100, servingGrams),
      confidence: _MealResultConfidenceCodes.database,
      portionNotes: hinweis.encode(),
      sourceLabel: MealResultSource.openFoodFacts.code,
      barcode: code,
      brand: brand,
      // Only an EXPLICITLY reported 0 (water, zero drink) is a measurement; the
      // `?? 0` parser fallback above never satisfies this, because the detector
      // reads the raw fields. So is a known density whose serving rounds to
      // 0 kcal (a 2 g tea bag): the label has numbers, the portion is tiny.
      explicitZeroKcal:
          calories == 0 &&
          (kcalPer100G > 0 || offMeldetExplizitNullKcal(product)),
      imageUrl: _offImageUrl(product),
      proteinPer100G: protein100,
      carbsPer100G: carbs100,
      fatPer100G: fat100,
    );
  }

  /// Builds the result of a MANUALLY entered food (manual_meal_sheet): label
  /// values per 100 g plus the eaten portion. Inputs are form-validated, so the
  /// clamps here are defensive only, not repair. [barcode] makes it the
  /// user's own product for that code ([isOwnProduct]).
  factory MealAnalysisResult.manualEntry({
    required String name,
    required int kcalPer100G,
    required int grams,
    int? proteinPer100G,
    int? carbsPer100G,
    int? fatPer100G,
    String? barcode,
  }) {
    final zielGramm = clampPortionGrams(grams);
    final dichte = clampKcalPer100G(kcalPer100G);
    final kalorien = clampMealCaloriesKcal(dichte * zielGramm / 100);
    return MealAnalysisResult(
      mealName: clampMealName(name),
      caloriesKcal: kalorien,
      estimatedGrams: zielGramm,
      kcalPer100G: dichte,
      protein: macroForGrams(proteinPer100G?.toDouble(), zielGramm),
      carbs: macroForGrams(carbsPer100G?.toDouble(), zielGramm),
      fat: macroForGrams(fatPer100G?.toDouble(), zielGramm),
      confidence: _MealResultConfidenceCodes.manual,
      portionNotes: MealResultPortionNote.manual.code,
      sourceLabel: _MealResultSourceCodes.manual,
      barcode: clampBarcode(barcode),
      // This includes a positive label value rounded to zero for the portion.
      explicitZeroKcal: kalorien == 0 && kcalPer100G >= 0,
      proteinPer100G: proteinPer100G?.toDouble(),
      carbsPer100G: carbsPer100G?.toDouble(),
      fatPer100G: fatPer100G?.toDouble(),
    );
  }

  /// A quick entry (E4): totals typed by hand without a weight, such as a
  /// restaurant meal. No AI quota, no lookup.
  ///
  /// Stored with 0 g and no density, so [hasNoPortionWeight] keeps its
  /// calories through every gram adjustment. An empty [name] stores
  /// [PersistedLabels.quickEntryName], resolved per language on display.
  /// Macros are optional totals in grams; a missing one stays unknown.
  /// [servings] preserves the portion count when editing these totals.
  factory MealAnalysisResult.quickEntry({
    required String name,
    required int caloriesKcal,
    double? proteinG,
    double? carbsG,
    double? fatG,
    String? barcode,
    double? servings,
  }) {
    final kalorien = clampMealCaloriesKcal(caloriesKcal);
    String makro(double? gramm) =>
        gramm == null || !gramm.isFinite ? _makroUnbekannt : _formatMacroG(gramm);
    return MealAnalysisResult(
      mealName: clampMealName(name, fallback: PersistedLabels.quickEntryName),
      caloriesKcal: kalorien,
      estimatedGrams: 0,
      kcalPer100G: 0,
      protein: makro(proteinG),
      carbs: makro(carbsG),
      fat: makro(fatG),
      confidence: _MealResultConfidenceCodes.manual,
      portionNotes: MealResultPortionNote.quick.code,
      sourceLabel: _MealResultSourceCodes.manual,
      barcode: clampBarcode(barcode),
      servings: servings != null && servings >= 0.1 && servings <= 100
          ? servings
          : null,
      // A typed 0 is a statement (black coffee), not the unknown sentinel.
      explicitZeroKcal: kalorien == 0,
    );
  }

  static List<MealComponent> _readItems(Map<String, dynamic> json) {
    for (final key in const ['items', 'components', 'foods', 'foodItems']) {
      final value = json[key];
      if (value is List) {
        return value
            .whereType<Map<dynamic, dynamic>>()
            .map(
              (item) => MealComponent.fromJson(
                item.map(
                  (itemKey, itemValue) =>
                      MapEntry(itemKey.toString(), itemValue),
                ),
              ),
            )
            .where((item) => item.name.trim().isNotEmpty)
            .toList(growable: false);
      }
    }
    return const <MealComponent>[];
  }

  // -------------------------------------------------------------------------
  // Open Food Facts: reference base, kJ conversion, plausibility (B7)
  // -------------------------------------------------------------------------

  /// Reads kcal **per 100 g** from the OFF nutriments, or `null`.
  ///
  /// Order and reasoning:
  ///
  /// 1. `energy-kcal_100g` / `energy_kcal_100g` — explicitly per 100 g.
  /// 2. `energy-kcal_value` **only** when `nutrition_data_per == '100g'`: the
  ///    field is base-dependent in OFF and holds the serving value for
  ///    per-serving products. Without the base it is unusable — better no
  ///    number than one with an unknown reference.
  /// 3. kJ. `energy-kj_100g` is unambiguous; `energy_100g` has no unit and is
  ///    kJ by OFF convention unless `energy_unit` says `kcal`.
  ///
  /// Every candidate must pass [isPlausibleKcalPer100G]. An implausible value
  /// is **dropped, not converted**: assuming 2180 is the kJ figure for 521 kcal
  /// is a guess, and a wrong-but-plausible number goes unnoticed in the diary
  /// while a missing one does not.
  static double? _offKcalPer100G(
    Map<String, dynamic> product,
    Map<String, dynamic> nutriments,
  ) {
    final proHundert = readMealNumber(nutriments, const [
      'energy-kcal_100g',
      'energy_kcal_100g',
    ]);
    // A 0 against a positive energy field is a gap, not a value.
    final energiePositiv = _offEnergiePositiv(nutriments);
    if (proHundert != null &&
        isPlausibleKcalPer100G(proHundert) &&
        !(proHundert == 0 && energiePositiv)) {
      return proHundert;
    }

    if (_offBasisIst100G(product)) {
      final basisWert = readMealNumber(nutriments, const ['energy-kcal_value']);
      if (basisWert != null &&
          isPlausibleKcalPer100G(basisWert) &&
          !(basisWert == 0 && energiePositiv)) {
        return basisWert;
      }
    }

    final kj = readMealNumber(nutriments, const ['energy-kj_100g']);
    if (kj != null && !(kj == 0 && energiePositiv)) {
      final umgerechnet = kj / PlausibilityLimits.kjPerKcal;
      if (isPlausibleKcalPer100G(umgerechnet)) {
        return umgerechnet;
      }
    }

    final generisch = readMealNumber(nutriments, const ['energy_100g']);
    if (generisch != null) {
      final einheit = _firstNonEmptyString(nutriments, const [
        'energy_unit',
      ])?.toLowerCase();
      final wert = einheit == 'kcal'
          ? generisch
          : generisch / PlausibilityLimits.kjPerKcal;
      if (isPlausibleKcalPer100G(wert)) {
        return wert;
      }
    }

    return null;
  }

  /// Whether the OFF nutriments state energy EXPLICITLY as 0 (water, tea, zero
  /// drinks). Only then is a parsed 0 a measurement, and the energy filter may
  /// let it be logged instead of claiming "no nutrition data".
  ///
  /// Candidates and precedence mirror [_offKcalPer100G]: the preferred field
  /// decides if present (a 0 in a lower-ranked field next to a filled kcal
  /// field is not a 0-kcal statement); `energy-kcal_value` counts only on a
  /// 100 g base; kJ needs no conversion, 0 kJ is 0 kcal. A 0 kcal next to a
  /// positive energy field states nothing: the record contradicts itself.
  static bool offMeldetExplizitNullKcal(Map<String, dynamic> product) {
    final nutriments = product['nutriments'] is Map<String, dynamic>
        ? product['nutriments'] as Map<String, dynamic>
        : <String, dynamic>{};
    final energiePositiv = _offEnergiePositiv(nutriments);
    final proHundert = readMealNumber(nutriments, const [
      'energy-kcal_100g',
      'energy_kcal_100g',
    ]);
    if (proHundert != null) {
      return proHundert == 0 && !energiePositiv;
    }
    if (_offBasisIst100G(product)) {
      final basisWert = readMealNumber(nutriments, const ['energy-kcal_value']);
      if (basisWert != null) {
        return basisWert == 0 && !energiePositiv;
      }
    }
    final kj = readMealNumber(nutriments, const [
      'energy-kj_100g',
      'energy_100g',
    ]);
    return kj != null && kj == 0 && !energiePositiv;
  }

  /// Whether a kJ or unit-less energy field per 100 g holds more than 0.
  static bool _offEnergiePositiv(Map<String, dynamic> nutriments) {
    for (final key in const ['energy-kj_100g', 'energy_100g']) {
      final wert = readMealNumber(nutriments, <String>[key]);
      if (wert != null && wert.isFinite && wert > 0) return true;
    }
    return false;
  }

  /// One macro per 100 g from the OFF nutriments, or `null` when it is
  /// missing or impossible (below 0 or above
  /// [PlausibilityLimits.macroPer100GMax]). Dropped, not clamped, like an
  /// implausible energy value: scaled to the serving, a unit slip in the
  /// record would otherwise reach the diary as a measurement.
  static double? _offMacroPer100G(Map<String, dynamic> nutriments, String key) {
    final wert = readMealNumber(nutriments, <String>[key]);
    if (wert == null ||
        !wert.isFinite ||
        wert < 0 ||
        wert > PlausibilityLimits.macroPer100GMax) {
      return null;
    }
    return wert;
  }

  static bool _offBasisIst100G(Map<String, dynamic> product) {
    final basis = product['nutrition_data_per']
        ?.toString()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), '');
    return basis == '100g';
  }

  /// Serving size from OFF, always 1..10000 g.
  ///
  /// A `serving_quantity` outside that range is a mis-filled column, not a
  /// portion. Rather than clamping it to 10000 g (inventing a 10 kg plate),
  /// fall back to the 100 g base the nutriments are normalised to anyway.
  static int _offServingGrams(Map<String, dynamic> product) {
    final menge = readMealNumber(product, const ['serving_quantity']);
    if (menge != null && isPlausiblePortionGrams(menge)) {
      return clampPortionGrams(menge);
    }
    // The text names the same serving and gets the same check: a sub-gram
    // serving (one mint, "0,49 g") also falls back to the 100 g base.
    final ausText = gramsInServingText(product['serving_size']?.toString());
    if (ausText != null && isPlausiblePortionGrams(ausText)) {
      return clampPortionGrams(ausText);
    }
    return 100;
  }

  // -------------------------------------------------------------------------
  // Macros per component (B8)
  // -------------------------------------------------------------------------

  /// Sums the macros of all items — only if **every** item carries them. A
  /// partial sum would be systematically too low, i.e. another invented number.
  static _MacroTriple? _macrosFromItems(List<MealComponent> posten) {
    if (posten.isEmpty || !posten.every((item) => item.hasMacros)) {
      return null;
    }
    var protein = 0.0;
    var carbs = 0.0;
    var fat = 0.0;
    for (final item in posten) {
      protein += item.proteinG!;
      carbs += item.carbsG!;
      fat += item.fatG!;
    }
    return _MacroTriple(protein, carbs, fat);
  }

  /// Shared gram factor when [neu] holds the same items in the same order as
  /// [alt], all rescaled by that factor — otherwise `null`.
  ///
  /// Factor 1.0 is the common case: the user opens the components and confirms
  /// without changing anything, so the macros stay as they were.
  static double? _uniformFactor(
    List<MealComponent> neu,
    List<MealComponent> alt,
  ) {
    if (neu.isEmpty || neu.length != alt.length) {
      return null;
    }
    double? faktor;
    for (var i = 0; i < neu.length; i++) {
      if (neu[i].name != alt[i].name) {
        return null;
      }
      final altG = alt[i].grams;
      final neuG = neu[i].grams;
      if (altG <= 0) {
        // No reference, no factor. As long as nothing changed either, the item
        // is neutral for this question.
        if (neuG != altG) {
          return null;
        }
        continue;
      }
      final aktuell = neuG / altG;
      // A replacement may have the same name and weight but new nutrition.
      // Accept either rounding of a rescale (from density or from kcal).
      if (neu[i].caloriesKcal != alt[i].adjustedToGrams(neuG).caloriesKcal &&
          neu[i].caloriesKcal !=
              clampMealCaloriesKcal(alt[i].caloriesKcal * aktuell)) {
        return null;
      }
      if (faktor == null) {
        faktor = aktuell;
      } else if ((aktuell - faktor).abs() > faktor * 0.02) {
        return null;
      }
    }
    return faktor;
  }

  // -------------------------------------------------------------------------
  // Reading with "<= 0 means missing" semantics
  // -------------------------------------------------------------------------

  /// A missing or invalid primary value must not hide a valid alias.
  static int? _readPositiveInt(Map<String, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = parseMealNumber(json[key])?.round();
      if (value != null && value > 0) return value;
    }
    return null;
  }

  /// Like [readMealNumber], but `<= 0`, non-finite and physically impossible
  /// densities (> 900 kcal/100 g) count as "missing".
  static double? _readPlausibleDouble(
    Map<String, dynamic> json,
    List<String> keys,
  ) {
    for (final key in keys) {
      final value = parseMealNumber(json[key]);
      if (value != null && value > 0 && isPlausibleKcalPer100G(value)) {
        return value;
      }
    }
    return null;
  }

  /// Null for null AND whitespace-only — the server's "no explanation" is ''.
  static String? _nonEmpty(String? raw) {
    final trimmed = raw?.trim();
    return trimmed == null || trimmed.isEmpty ? null : raw;
  }

  static String? _firstNonEmptyString(
    Map<String, dynamic> json,
    List<String> keys,
  ) {
    for (final key in keys) {
      final value = json[key]?.toString().trim();
      if (value != null && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  /// The first usable photo of an OFF product, small front shot first.
  static String? _offImageUrl(Map<String, dynamic> product) {
    for (final key in const [
      'image_front_small_url',
      'image_front_url',
      'image_small_url',
      'image_url',
    ]) {
      final url = sanitizeProductImageUrl(product[key]);
      if (url != null) return url;
    }
    return null;
  }

  /// Scales a per-100 g macro value to [grams] and formats it. Public because
  /// both [MealAnalysisResult.fromOpenFoodFacts] and
  /// [MealAnalysisResult.manualEntry] need the same formatter.
  static String macroForGrams(double? per100G, int grams) {
    if (per100G == null || !per100G.isFinite) {
      return _makroUnbekannt;
    }
    return _formatMacroG(per100G * grams / 100);
  }

  /// [per100G] as a macro per 100 g that still reproduces [text] at [grams],
  /// else null. Raw on purpose: payloads from other devices are read through
  /// it, so a non-number, an impossible amount or a value the text has moved
  /// away from (a hand edit, an older build that rescaled the text alone)
  /// leaves the text in charge.
  static double? checkedMacroPer100G(String text, int grams, Object? per100G) {
    if (per100G is! num) return null;
    final value = per100G.toDouble();
    if (!value.isFinite ||
        value < 0 ||
        value > PlausibilityLimits.macroPer100GMax) {
      return null;
    }
    return macroForGrams(value, grams) == text ? value : null;
  }

  /// Formats a macro value in grams, clamped to the DB limit (0..1000 g).
  /// Whole values without a decimal, otherwise one digit with a German comma:
  /// the stored format older builds read. Displays convert it with
  /// [PersistedLabels.macroText].
  static String _formatMacroG(double wert) {
    if (!wert.isFinite) {
      return _makroUnbekannt;
    }
    final geklemmt = clampMealMacroG(wert);
    if ((geklemmt - geklemmt.roundToDouble()).abs() < 0.05) {
      return '${geklemmt.round()} g';
    }
    return '${geklemmt.toStringAsFixed(1).replaceAll('.', ',')} g';
  }

  /// Turns a raw macro value from the function response into text.
  ///
  /// `null` (the key is always present, the value may be null), anything
  /// unparseable and a negative value become "unknown" rather than an
  /// invented number. So does a macro heavier than the measured
  /// [portionGrams] (above [PlausibilityLimits.macroPer100GMax] per 100 g,
  /// the rule for product data and described meals): a "250 g" carbs line
  /// on a 200 g plate would reach the day totals as a measurement.
  static String _macroTextFromRaw(Object? raw, {int? portionGrams}) {
    final wert = parseMealNumber(raw);
    if (wert == null || wert < 0) {
      return _makroUnbekannt;
    }
    if (portionGrams != null &&
        portionGrams > 0 &&
        wert * 100 / portionGrams > PlausibilityLimits.macroPer100GMax) {
      return _makroUnbekannt;
    }
    return _formatMacroG(wert);
  }

  /// First gram figure in a text, decimals included ("0,49 g" is 0.49, not
  /// 49). Only for OFF's `serving_size`, a field that carries exactly ONE
  /// serving. For model explanation text see [_unambiguousGramsFromText].
  static double? gramsInServingText(String? value) {
    if (value == null) {
      return null;
    }
    final match = _servingGramsPattern.firstMatch(value.toLowerCase());
    return parseMealNumber(match?.group(1));
  }

  /// A number not started mid-number, then a gram unit ("g", "gr", "gramm",
  /// "grams") not followed by a letter: "1 glass" holds no gram figure.
  static final RegExp _servingGramsPattern = RegExp(
    r'(?<![\d.,])([-\u2212]?\d+(?:[.,]\d+)?)\s*g(?:r|rs|ramm|ramme|rammes|rams?)?'
    r'(?![a-zäöüß])',
  );

  /// Grams from model explanation text, but only when it carries EXACTLY ONE
  /// gram figure (Komplettreview 2026-08-19, finding 3).
  ///
  /// `explanation` is a size rationale and typically names several weights
  /// ('about 120 g pasta with 80 g sauce'); reading the first as the TOTAL is
  /// guessing. The word boundary also keeps '120 gebraten' out.
  static int? _unambiguousGramsFromText(String? value) {
    if (value == null) {
      return null;
    }
    final matches = _servingGramsPattern.allMatches(value.toLowerCase());
    if (matches.length != 1) return null;
    final grams = parseMealNumber(matches.single.group(1));
    return grams != null && isPlausiblePortionGrams(grams)
        ? grams.round()
        : null;
  }

  /// Reference densities for a handful of raw foods the model often returns
  /// without numbers. Weakest source of the density chain in
  /// [MealAnalysisResult.fromEdgeFunction]; composite dishes go through
  /// `autoSplitItems`.
  static const Map<String, double> _referenzKcalPer100G = <String, double>{
    'apfel': 52,
    'äpfel': 52,
    'apple': 52,
    'apples': 52,
    'banane': 89,
    'bananen': 89,
    'banana': 89,
    'bananas': 89,
    'orange': 47,
    'orangen': 47,
    'oranges': 47,
    'erdbeere': 32,
    'erdbeeren': 32,
    'strawberry': 32,
    'strawberries': 32,
  };

  /// Reference density for a meal name — only on an EXACT match of the
  /// normalised name. A substring search gave 'Erdbeerkuchen' the 32 kcal/100 g
  /// of a strawberry. The table knows only whole, raw foods; anything more
  /// specific gets no answer.
  static double? _knownKcalPer100G(String mealName) {
    final name = mealName.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    return _referenzKcalPer100G[name];
  }

  /// Rescales item calories proportionally and sum-exactly onto [gesamtKcal].
  ///
  /// **The model total wins over the item sum**, for the same reason it wins
  /// over the density in [adjustedToGrams]: it is the number the user sees and
  /// confirms, the items are its breakdown. Hence
  /// `adjustedToItems(items).caloriesKcal == caloriesKcal`.
  ///
  /// Items keep their ratios and grams (density follows); macros stay
  /// untouched, being a separate model statement. Without a reference nothing
  /// is computed — an item list with no calories at all stays unchanged rather
  /// than getting an invented distribution. The GRAM sum is left alone on
  /// purpose: shifting it would reweight every item and its macros.
  static List<MealComponent> _itemsMitGesamtKcal(
    List<MealComponent> posten,
    int gesamtKcal,
  ) {
    if (posten.isEmpty || gesamtKcal <= 0) {
      return posten;
    }
    final summe = posten.fold<int>(0, (sum, item) => sum + item.caloriesKcal);
    if (summe <= 0 || summe == gesamtKcal) {
      return posten;
    }
    final faktor = gesamtKcal / summe;
    final neu = posten
        .map(
          (item) => _mitKcal(
            item,
            clampMealCaloriesKcal(item.caloriesKcal * faktor),
          ),
        )
        .toList();
    // Rounding remainder onto the largest item, or the sum misses its target
    // and the invariant above would only hold approximately.
    final rest =
        gesamtKcal - neu.fold<int>(0, (sum, item) => sum + item.caloriesKcal);
    if (rest != 0) {
      var groesster = 0;
      for (var i = 1; i < neu.length; i++) {
        if (neu[i].caloriesKcal > neu[groesster].caloriesKcal) {
          groesster = i;
        }
      }
      neu[groesster] = _mitKcal(
        neu[groesster],
        clampMealCaloriesKcal(neu[groesster].caloriesKcal + rest),
      );
    }
    return List<MealComponent>.of(neu, growable: false);
  }

  /// [MealComponent] has no `copyWith`, so the item is rebuilt. Density follows
  /// the new calorie count; grams and macros stay as the model reported them.
  static MealComponent _mitKcal(MealComponent item, int kcal) => MealComponent(
    name: item.name,
    grams: item.grams,
    caloriesKcal: kcal,
    kcalPer100G: item.grams > 0 && kcal > 0
        ? clampKcalPer100G(kcal * 100 / item.grams)
        : item.kcalPer100G,
    proteinG: item.proteinG,
    carbsG: item.carbsG,
    fatG: item.fatG,
  );

  static (String, double)? _macroNumber(String value) {
    final token = RegExp(r'(\d+(?:[,.]\d+)?)').firstMatch(value)?.group(1);
    if (token == null) return null;
    final number = double.tryParse(token.replaceAll(',', '.'));
    return number == null ? null : (token, number);
  }

  /// Scales the number inside a macro text by [factor].
  ///
  /// Only valid for **uniform** portion changes: same dish, more or less of it.
  /// Once the composition changes, the mass ratio is the wrong measure — see
  /// [adjustedToItems].
  static String _scaleMacroText(String value, double factor) {
    final parsed = _macroNumber(value);
    if (parsed == null) return value;
    final scaled = clampMealMacroG(parsed.$2 * factor);
    final formatted = (scaled - scaled.roundToDouble()).abs() < 0.05
        ? scaled.round().toString()
        : scaled.toStringAsFixed(1);
    return value.replaceFirst(parsed.$1, formatted.replaceAll('.', ','));
  }

  /// Normalises a raw model value (`'high'`/`'HIGH'`/`'High'` — the model is
  /// not strict here) to the neutral persistence code. Unknown values pass
  /// through unchanged.
  static String _confidenceCodeFromModel(String value) {
    switch (value.toLowerCase()) {
      case 'high':
        return _MealResultConfidenceCodes.high;
      case 'medium':
        return _MealResultConfidenceCodes.medium;
      case 'low':
        return _MealResultConfidenceCodes.low;
      default:
        return value;
    }
  }
}

/// Macro sum in grams. Internal only; exists so
/// [MealAnalysisResult.adjustedToItems] can return three values.
class _MacroTriple {
  const _MacroTriple(this.protein, this.carbs, this.fat);

  final double protein;
  final double carbs;
  final double fat;
}
