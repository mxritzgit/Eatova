import 'model_limits.dart';
import 'persisted_labels.dart';

/// Numeric scan and product fields can include units ("ca. 150 g").
/// Keep the sign so the field's own range check can reject negative values.
double? parseMealNumber(Object? raw) {
  if (raw is num && raw.isFinite) return raw.toDouble();
  if (raw is! String) return null;
  final text = raw.replaceAll(',', '.').replaceAll('\u2212', '-');
  final match = _mealNumber.firstMatch(text);
  if (match == null) return null;
  final value = double.tryParse(match.group(0)!);
  return value != null && value.isFinite ? value : null;
}

final RegExp _mealNumber = RegExp(
  r'-?(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?',
);

/// First numeric field among the accepted aliases, in order.
double? readMealNumber(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = parseMealNumber(json[key]);
    if (value != null) return value;
  }
  return null;
}

/// Whether a portion of [grams] with [caloriesKcal] rescales by [density]
/// (kcal/100 g, already checked for plausibility) instead of by its calories.
///
/// Yes when calories and grams give nothing, or when the density reproduces
/// the calories: it is then the same figure before rounding. A 1 g serving of
/// a 153 kcal/100 g product stores 2 kcal; scaling that 2 showed 200 kcal per
/// 100 g. A density that contradicts the calories never wins (B1).
bool densityScalesPortion(double? density, int grams, int caloriesKcal) =>
    density != null &&
    (grams <= 0 ||
        caloriesKcal <= 0 ||
        clampMealCaloriesKcal(density * grams / 100) == caloriesKcal);

class MealComponent {
  const MealComponent({
    required this.name,
    required this.grams,
    required this.caloriesKcal,
    this.kcalPer100G,
    this.proteinG,
    this.carbsG,
    this.fatG,
  });

  final String name;
  final int grams;
  final int caloriesKcal;
  final double? kcalPer100G;

  /// Macros of this component in grams; optional because neither the scan
  /// model nor the component dialog supply them. `null` means unknown, not 0 g.
  final double? proteinG;
  final double? carbsG;
  final double? fatG;

  /// `true` if this item carries complete macros — the precondition for
  /// `MealAnalysisResult.adjustedToItems` summing macros from the items.
  bool get hasMacros => proteinG != null && carbsG != null && fatG != null;

  /// kcal/100 g if usable, else `null` (docs/REVIEW-2026-08-08.md, B1).
  ///
  /// Three cases count as missing: `null`; `<= 0`, because the server clamps
  /// unparsable values to `0` and `??` never fires on `0.0` (the source of the
  /// 0-kcal entries); and `> 900`, in practice a kJ figure in a kcal field.
  double? get effectiveKcalPer100G {
    final wert = kcalPer100G;
    if (wert == null || !wert.isFinite || wert <= 0) {
      return null;
    }
    return isPlausibleKcalPer100G(wert) ? wert : null;
  }

  /// Rescales this item to [adjustedGrams].
  ///
  /// `caloriesKcal` is authoritative — the number the user saw and confirmed.
  /// Density is only used where [densityScalesPortion] allows it, which keeps
  /// the invariant that `adjustedToGrams(grams)` does not change the calories.
  MealComponent adjustedToGrams(int adjustedGrams) =>
      _rescale(adjustedGrams, preview: false);

  /// For the editor only. Keep oversized numbers visible until the user
  /// corrects them, before applying the diary row limits.
  MealComponent previewAtGrams(int adjustedGrams) =>
      _rescale(adjustedGrams, preview: true);

  MealComponent _rescale(int adjustedGrams, {required bool preview}) {
    int kcal(double value) =>
        preview ? value.round() : clampMealCaloriesKcal(value);

    final zielGramm = clampPortionGrams(adjustedGrams);
    final dichte = effectiveKcalPer100G;
    final ausDichte = densityScalesPortion(dichte, grams, caloriesKcal);
    final int neueKcal;
    if (ausDichte) {
      neueKcal = kcal(dichte! * zielGramm / 100);
    } else if (grams > 0 && caloriesKcal > 0) {
      neueKcal = kcal(caloriesKcal * zielGramm / grams);
    } else {
      neueKcal = 0;
    }
    final neueDichte = ausDichte
        ? dichte
        : (neueKcal > 0 ? neueKcal * 100 / zielGramm : dichte);
    final faktor = grams > 0 ? zielGramm / grams : 1.0;

    double? macro(double? value) =>
        preview && value != null ? value * faktor : _skaliert(value, faktor);

    return MealComponent(
      name: name,
      grams: zielGramm,
      caloriesKcal: neueKcal,
      kcalPer100G: neueDichte == null ? null : clampKcalPer100G(neueDichte),
      proteinG: macro(proteinG),
      carbsG: macro(carbsG),
      fatG: macro(fatG),
    );
  }

  /// Scales calories and macros by [factor] at unchanged grams: an item
  /// without a mass (0 g) still follows its meal's portion, where
  /// [adjustedToGrams] would turn it into 1 g with 0 kcal.
  MealComponent scaledBy(double factor) => MealComponent(
    name: name,
    grams: grams,
    caloriesKcal: clampMealCaloriesKcal(caloriesKcal * factor),
    kcalPer100G: kcalPer100G,
    proteinG: _skaliert(proteinG, factor),
    carbsG: _skaliert(carbsG, factor),
    fatG: _skaliert(fatG, factor),
  );

  factory MealComponent.fromJson(Map<String, dynamic> json) {
    final name =
        _firstNonEmptyString(json, const ['name', 'item', 'food', 'label']) ??
        PersistedLabels.ingredientNameFallback;
    final grams =
        readMealNumber(json, const [
          'grams',
          'estimatedGrams',
          'weightG',
          'quantityG',
          'portionGrams',
        ])?.round() ??
        0;
    // Density is read clamped: 0 and a kJ figure in the kcal field both mean
    // unknown, not 0 kcal/100 g.
    final rohDichte = readMealNumber(json, const [
      'kcalPer100G',
      'caloriesPer100G',
      'caloriesPer100g',
      'kcalPer100g',
    ]);
    final kcalPer100 =
        rohDichte == null || rohDichte <= 0 || !isPlausibleKcalPer100G(rohDichte)
        ? null
        : rohDichte;
    final geklemmteGramm = clampMealEstimatedG(grams);
    final calories =
        readMealNumber(json, const ['caloriesKcal', 'kcal', 'calories'])
            ?.round() ??
        (kcalPer100 != null && geklemmteGramm > 0
            ? (kcalPer100 * geklemmteGramm / 100).round()
            : 0);

    double? macro(List<String> keys) {
      final value = readMealNumber(json, keys);
      if (value == null || value < 0) return null;
      if (geklemmteGramm > 0 &&
          value * 100 / geklemmteGramm > PlausibilityLimits.macroPer100GMax) {
        return null;
      }
      return clampMealMacroG(value);
    }

    return MealComponent(
      name: name,
      grams: geklemmteGramm,
      caloriesKcal: clampMealCaloriesKcal(calories),
      kcalPer100G: kcalPer100,
      proteinG: macro(const ['proteinG', 'protein_g', 'protein']),
      carbsG: macro(const ['carbsG', 'carbs_g', 'carbs']),
      fatG: macro(const ['fatG', 'fat_g', 'fat']),
    );
  }

  static double? _skaliert(double? wert, double faktor) =>
      wert == null ? null : clampMealMacroG(wert * faktor);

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
}
