// Matches a described meal against the user's foods and the product
// database, and the editable draft the review step shows.
// Contract: docs/MEAL-DESCRIBE.md.

import 'dart:math' as math;

import '../models/described_meal.dart';
import '../models/favorite_meal.dart';
import '../models/fitness_recipe.dart' show foldRecipeSearchText;
import '../models/logged_meal.dart';
import '../models/meal_analysis_result.dart';
import '../models/meal_component.dart';
import '../models/model_limits.dart';
import 'eatova_http.dart' show ChainDeadline;
import 'open_food_facts_product_service.dart';

/// Where a draft line's numbers come from.
enum DraftItemOrigin { favorite, product, estimate }

/// One food a draft line can use. Values are per 100 g so the line can be
/// re-portioned without asking the source again.
class DraftCandidate {
  const DraftCandidate({
    required this.origin,
    required this.title,
    required this.kcalPer100G,
    this.brand,
    this.proteinPer100G,
    this.carbsPer100G,
    this.fatPer100G,
    this.servingGrams,
    this.servingUnit,
    this.barcode,
    this.explicitZeroKcal = false,
  });

  final DraftItemOrigin origin;

  /// Products and favorites carry their diary name, which for products
  /// already includes the brand ("Nutella · Ferrero").
  final String title;
  final String? brand;
  final double kcalPer100G;

  /// Null means unknown, not 0 g.
  final double? proteinPer100G;
  final double? carbsPer100G;
  final double? fatPer100G;

  /// One serving or piece in grams, when the source states it.
  final int? servingGrams;

  /// What [servingGrams] counts ("1 Scheibe (28 g)": a slice); null for a
  /// plain weight ("40 g"), which a counted amount cannot follow.
  final CountUnit? servingUnit;

  /// Product barcode, for products and product favorites only.
  final String? barcode;

  /// A 0 in [kcalPer100G] that is measured (water), as in
  /// [MealAnalysisResult.explicitZeroKcal]. Never on the estimate: the
  /// model's 0 means unknown.
  final bool explicitZeroKcal;
}

/// One line of the draft: the described food, the chosen candidate and the
/// alternatives the user can switch to.
class DraftFoodItem {
  const DraftFoodItem({
    required this.described,
    required this.selected,
    required this.candidates,
    required this.grams,
  });

  final DescribedFoodItem described;
  final DraftCandidate selected;

  /// Best first, at most four, always including the model's estimate, so a
  /// line never ends up without numbers.
  final List<DraftCandidate> candidates;

  final int grams;

  bool get isEstimate => selected.origin == DraftItemOrigin.estimate;

  // Show the actual amount in the draft. Only the diary projection clamps.
  int get caloriesKcal => (selected.kcalPer100G * grams / 100).round();

  /// Macros in grams for [grams]; null means unknown, not 0 g. A product or
  /// favorite without one takes the line's estimate ([hasEstimatedMacros]).
  double? get proteinG => _forGrams(macrosPer100G.protein);
  double? get carbsG => _forGrams(macrosPer100G.carbs);
  double? get fatG => _forGrams(macrosPer100G.fat);

  /// A macro of [selected] is unknown and comes from the line's AI estimate.
  bool get hasEstimatedMacros => macrosPer100G.estimated;

  double? _forGrams(double? per100G) =>
      per100G == null ? null : per100G * grams / 100;

  /// [selected]'s macros per 100 g, a missing one taken from the estimate
  /// among [candidates] when the data allows it: all three together may not
  /// carry more energy (4/4/9 kcal per g) than [_macroEnergySlack] times the
  /// source's kcal, or the estimate describes another food.
  ({double? protein, double? carbs, double? fat, bool estimated})
  get macrosPer100G {
    final own = selected;
    final known = (
      protein: own.proteinPer100G,
      carbs: own.carbsPer100G,
      fat: own.fatPer100G,
      estimated: false,
    );
    if (own.origin == DraftItemOrigin.estimate ||
        (known.protein != null && known.carbs != null && known.fat != null)) {
      return known;
    }
    DraftCandidate? estimate;
    for (final candidate in candidates) {
      if (candidate.origin == DraftItemOrigin.estimate) estimate = candidate;
    }
    if (estimate == null) return known;
    final protein = known.protein ?? estimate.proteinPer100G;
    final carbs = known.carbs ?? estimate.carbsPer100G;
    final fat = known.fat ?? estimate.fatPer100G;
    if (protein == known.protein && carbs == known.carbs && fat == known.fat) {
      return known;
    }
    final energy = 4 * (protein ?? 0) + 4 * (carbs ?? 0) + 9 * (fat ?? 0);
    if (energy > own.kcalPer100G * _macroEnergySlack) return known;
    return (protein: protein, carbs: carbs, fat: fat, estimated: true);
  }

  /// Labels round and the 4/4/9 factors are averages, so the macros' energy
  /// may exceed the stated kcal a little.
  static const double _macroEnergySlack = 1.2;

  /// The same line with another portion.
  DraftFoodItem withGrams(int grams) => DraftFoodItem(
    described: described,
    selected: selected,
    candidates: candidates,
    grams: clampPortionGrams(grams, fallback: this.grams),
  );

  /// The same line with another candidate. A stated countable amount ("1
  /// Scheibe") follows the new candidate's serving when it counts the same
  /// unit (see [portionGramsFor]).
  DraftFoodItem withCandidate(DraftCandidate candidate) => DraftFoodItem(
    described: described,
    selected: candidate,
    candidates: candidates,
    grams: portionGramsFor(described, candidate) ?? grams,
  );

  /// The diary component; the brand joins the name unless already in it.
  MealComponent toComponent() => _component(preview: false);

  MealComponent _component({required bool preview}) {
    double? macro(double? value) =>
        preview || value == null ? value : clampMealMacroG(value);

    final brand = selected.brand?.trim();
    final title = selected.title.trim();
    final named =
        brand == null ||
            brand.isEmpty ||
            title.toLowerCase().contains(brand.toLowerCase())
        ? title
        : '$title ($brand)';
    return MealComponent(
      name: clampMealName(named, fallback: described.name),
      grams: grams,
      caloriesKcal: preview ? caloriesKcal : clampMealCaloriesKcal(caloriesKcal),
      kcalPer100G: selected.kcalPer100G,
      proteinG: macro(proteinG),
      carbsG: macro(carbsG),
      fatG: macro(fatG),
    );
  }
}

/// Grams for [item] when it uses [candidate]: a stated countable amount
/// times the candidate's serving, else null (keep the current grams). Only
/// a serving of the same unit says what the amount weighs ("2 Scheiben"
/// with "1 Scheibe (28 g)"): a plain weight may be one slice or two, and a
/// "Portion" is the maker's, not the user's. A result more than
/// [_maxServingDeviation] times off the model's grams is mis-filled data.
/// The estimate's serving is the model's own reading of the amount, so it
/// returns the model's grams.
int? portionGramsFor(DescribedFoodItem item, DraftCandidate candidate) {
  if (item.gramsSource != DescribedGramsSource.stated) return null;
  final amount = _countOf(item.amountText);
  if (amount == null) return null;
  if (candidate.origin == DraftItemOrigin.estimate) return item.grams;
  final serving = candidate.servingGrams;
  if (serving == null ||
      amount.unit == CountUnit.portion ||
      candidate.servingUnit != amount.unit) {
    return null;
  }
  final grams = clampPortionGrams(serving * amount.count);
  final low = math.min(grams, item.grams);
  final high = math.max(grams, item.grams);
  return low > 0 && high <= low * _maxServingDeviation ? grams : null;
}

const double _maxServingDeviation = 2;

/// What a countable amount counts. Words that name one piece of the food
/// ("Ei", "Riegel", "Apfel") count pieces.
enum CountUnit { slice, piece, glass, cup, can, pack, portion }

/// The count of a countable amount ("1 Scheibe", "zwei Stück", "½ Portion"),
/// or null for weights and volumes ("200 g", "300 ml").
double? countableAmount(String? amountText) => _countOf(amountText)?.count;

({double count, CountUnit unit})? _countOf(String? amountText) {
  final text = amountText?.trim().toLowerCase();
  if (text == null || text.isEmpty) return null;
  final match = _countable.firstMatch(text);
  if (match == null) return null;
  final number = match.group(1)!.replaceAll(',', '.');
  final count = _countWords[number] ?? double.tryParse(number);
  final unit = _countUnits[match.group(2)!];
  return count == null || unit == null ? null : (count: count, unit: unit);
}

final RegExp _countable = RegExp(
  r'^(\d+(?:[.,]\d+)?|½|ein|eine|einen|einem|einer|zwei|drei|vier|fünf|'
  r'halbe?|a|an|one|two|three|four|five|half)\s+'
  r'(scheiben?|stücke?|stück|portionen?|gläser|glas|becher|riegel|tassen?|'
  r'eier|ei|brötchen|äpfel|apfel|bananen?|dosen?|packung(?:en)?|'
  r'slices?|pieces?|servings?|portions?|glass(?:es)?|cups?|bars?|eggs?|'
  r'rolls?|apples?|bananas?|cans?|packs?)(?=[\s.,;()]|$)',
  unicode: true,
);

/// Every unit word [_countable] matches, by what it counts. Double-quoted:
/// matching data, not UI text.
const Map<String, CountUnit> _countUnits = {
  "scheibe": CountUnit.slice,
  "scheiben": CountUnit.slice,
  "slice": CountUnit.slice,
  "slices": CountUnit.slice,
  "stück": CountUnit.piece,
  "stücke": CountUnit.piece,
  "piece": CountUnit.piece,
  "pieces": CountUnit.piece,
  "ei": CountUnit.piece,
  "eier": CountUnit.piece,
  "egg": CountUnit.piece,
  "eggs": CountUnit.piece,
  "riegel": CountUnit.piece,
  "bar": CountUnit.piece,
  "bars": CountUnit.piece,
  "brötchen": CountUnit.piece,
  "roll": CountUnit.piece,
  "rolls": CountUnit.piece,
  "apfel": CountUnit.piece,
  "äpfel": CountUnit.piece,
  "apple": CountUnit.piece,
  "apples": CountUnit.piece,
  "banane": CountUnit.piece,
  "bananen": CountUnit.piece,
  "banana": CountUnit.piece,
  "bananas": CountUnit.piece,
  "glas": CountUnit.glass,
  "gläser": CountUnit.glass,
  "glass": CountUnit.glass,
  "glasses": CountUnit.glass,
  "becher": CountUnit.cup,
  "tasse": CountUnit.cup,
  "tassen": CountUnit.cup,
  "cup": CountUnit.cup,
  "cups": CountUnit.cup,
  "dose": CountUnit.can,
  "dosen": CountUnit.can,
  "can": CountUnit.can,
  "cans": CountUnit.can,
  "packung": CountUnit.pack,
  "packungen": CountUnit.pack,
  "pack": CountUnit.pack,
  "packs": CountUnit.pack,
  "portion": CountUnit.portion,
  "portione": CountUnit.portion,
  "portionen": CountUnit.portion,
  "portions": CountUnit.portion,
  "serving": CountUnit.portion,
  "servings": CountUnit.portion,
};

const Map<String, double> _countWords = {
  '½': .5,
  'halb': .5,
  'halbe': .5,
  'half': .5,
  'ein': 1,
  'eine': 1,
  'einen': 1,
  'einem': 1,
  'einer': 1,
  'a': 1,
  'an': 1,
  'one': 1,
  'zwei': 2,
  'two': 2,
  'drei': 3,
  'three': 3,
  'vier': 4,
  'four': 4,
  'fünf': 5,
  'five': 5,
};

/// The model's estimate for [item] as a candidate; always has numbers.
///
/// The model's calories for its grams are authoritative, as everywhere in
/// the app: the density is derived from them and only replaced by the
/// stated one when the derivation is physically impossible. Macros per
/// 100 g come from the item's grams; an impossible one is unknown.
DraftCandidate estimateCandidateFor(DescribedFoodItem item) {
  final grams = item.grams;
  double? per100(double? forGrams) {
    if (forGrams == null || grams <= 0) return null;
    final value = forGrams * 100 / grams;
    return value.isFinite && value <= PlausibilityLimits.macroPer100GMax
        ? value
        : null;
  }

  return DraftCandidate(
    origin: DraftItemOrigin.estimate,
    title: item.name,
    kcalPer100G: _estimateDensity(item),
    proteinPer100G: per100(item.proteinG),
    carbsPer100G: per100(item.carbsG),
    fatPer100G: per100(item.fatG),
  );
}

double _estimateDensity(DescribedFoodItem item) {
  final calories = item.caloriesKcal;
  final stated = item.kcalPer100G;
  if (calories != null && calories > 0 && item.grams > 0) {
    final derived = calories * 100 / item.grams;
    if (isPlausibleKcalPer100G(derived)) return derived;
    return stated != null && stated > 0 ? stated : clampKcalPer100G(derived);
  }
  return stated != null && isPlausibleKcalPer100G(stated) ? stated : 0;
}

/// The editable result of a match; immutable, every edit returns a copy.
class MealDescriptionDraft {
  const MealDescriptionDraft({required this.meal, required this.items});

  final DescribedMeal meal;
  final List<DraftFoodItem> items;

  MealSlot? get slotHint => meal.slotHint;

  int get caloriesKcal =>
      items.fold<int>(0, (sum, item) => sum + item.caloriesKcal);

  /// A product or favorite can state zero or round to zero for the
  /// current portion. The model's zero is still unknown.
  bool get isMeasuredZero =>
      items.isNotEmpty &&
      items.every((item) {
        final source = item.selected;
        return !item.isEstimate &&
            isPlausiblePortionGrams(item.grams) &&
            (source.explicitZeroKcal ||
                isLoggableKcalPer100G(source.kcalPer100G)) &&
            item.caloriesKcal == 0;
      });

  MealTotalOverflow? get overflow => MealTotalOverflow.check(
    items.map((item) => item._component(preview: true)),
  );

  /// Whether [toResult] passes the log guards (`caloriesKcal > 0`, or a
  /// measured 0). A draft whose 0 kcal is the model's (water it read) is not
  /// loggable, like a scan of it.
  bool get isLoggable =>
      items.isNotEmpty &&
      overflow == null &&
      (caloriesKcal > 0 || isMeasuredZero);

  MealDescriptionDraft replaceItem(int index, DraftFoodItem item) =>
      MealDescriptionDraft(
        meal: meal,
        items: [
          for (var i = 0; i < items.length; i++) i == index ? item : items[i],
        ],
      );

  MealDescriptionDraft removeItem(int index) => MealDescriptionDraft(
    meal: meal,
    items: [
      for (var i = 0; i < items.length; i++)
        if (i != index) items[i],
    ],
  );

  /// The loggable result: one component per line, calories and grams summed
  /// from them, macros only when every line knows them (else unknown, see
  /// [MealAnalysisResult.adjustedToItems]). A product line's missing macro
  /// comes from its estimate ([DraftFoodItem.hasEstimatedMacros]).
  ///
  /// * Source "OpenFoodFacts" and confidence "database" only when every line
  ///   is product-backed (a product, or a favorite with a barcode) and none
  ///   took a macro from the estimate; otherwise "AI estimate" and the
  ///   model's own confidence. Never "Photo AI": there is no photo.
  /// * The portion note is the components note: the user confirmed the
  ///   lines and the totals are their sum, which stays true whichever
  ///   candidates were picked. The model's explanation would describe its
  ///   estimate, not the chosen products.
  /// * Not marked adjusted: a fresh description is not a change to an
  ///   earlier result, so the portion line reads "N items · X g".
  /// * A 0 kcal total is marked measured only when [isMeasuredZero].
  /// * The model's meal name only while every food it itemized is still a
  ///   line; after a removal the remaining lines' names ("Toastbrot" for
  ///   "Nutella-Toast" without the Nutella).
  MealAnalysisResult toResult() {
    final summed = meal.base.adjustedToItems([
      for (final item in items) item.toComponent(),
    ], allowMacroRescale: false);
    final productBacked =
        items.isNotEmpty && items.every((item) => _isProductBacked(item));
    // Per 100 g of the whole meal where every line knows the macro, so a
    // reuse of it rescales from the lines' values, not the rounded text.
    double? per100(String text, double? Function(DraftFoodItem) macro) {
      final grams = summed.estimatedGrams;
      if (items.isEmpty || grams <= 0) return null;
      var total = 0.0;
      for (final item in items) {
        final value = macro(item);
        if (value == null) return null;
        total += value;
      }
      return MealAnalysisResult.checkedMacroPer100G(
        text,
        grams,
        total * 100 / grams,
      );
    }

    return MealAnalysisResult(
      mealName: _mealName(summed.mealName),
      caloriesKcal: summed.caloriesKcal,
      estimatedGrams: summed.estimatedGrams,
      // A tiny measured serving can round to zero. Preserve the label's
      // density for reuse instead of deriving it from the rounded total.
      kcalPer100G: items.length == 1 && !items.single.isEstimate
          ? items.single.selected.kcalPer100G
          : summed.kcalPer100G,
      protein: summed.protein,
      carbs: summed.carbs,
      fat: summed.fat,
      confidence: productBacked
          ? MealResultConfidence.database.code
          : summed.confidence,
      portionNotes: summed.portionNotes,
      items: summed.items,
      sourceLabel: productBacked
          ? MealResultSource.openFoodFacts.code
          : MealResultSource.aiEstimate.code,
      explicitZeroKcal: isMeasuredZero,
      proteinPer100G: per100(summed.protein, (item) => item.proteinG),
      carbsPer100G: per100(summed.carbs, (item) => item.carbsG),
      fatPer100G: per100(summed.fat, (item) => item.fatG),
    );
  }

  /// Lines can only be removed, so fewer lines than items means a removal.
  String _mealName(String modelName) {
    if (items.isEmpty || items.length >= meal.items.length) return modelName;
    return clampMealName(
      items.map((item) => item.described.name.trim()).join(', '),
      fallback: modelName,
    );
  }

  static bool _isProductBacked(DraftFoodItem item) =>
      !item.hasEstimatedMacros &&
      switch (item.selected.origin) {
        DraftItemOrigin.product => true,
        DraftItemOrigin.favorite => item.selected.barcode != null,
        DraftItemOrigin.estimate => false,
      };
}

/// Builds the draft for a described meal.
abstract class MealDescriptionMatcher {
  Future<MealDescriptionDraft> match(DescribedMeal meal);
}

/// Production matcher: favorites and recents first, then
/// [ProductLookupService.searchProducts], all lines in parallel under one
/// time budget. A search that fails or runs out of time leaves the line on
/// its estimate; the match itself never fails because of a search.
///
/// Per line, at most [maxCandidates] candidates, best first: candidates that
/// may be auto-selected (a title that names the food, see [_fit], and a
/// loggable kcal/100 g within [maxDensityRatio] of the estimate), then the
/// estimate, then the rest as alternatives. Among the selectable ones a
/// named brand ranks first, then favorites, then the title closest to the
/// query, then the source's own order.
class ProductMealDescriptionMatcher implements MealDescriptionMatcher {
  const ProductMealDescriptionMatcher({
    required this.products,
    required this.favorites,
    this.budget = defaultBudget,
  });

  static const Duration defaultBudget = Duration(seconds: 8);
  static const int maxCandidates = 4;

  /// How far a product's kcal/100 g may sit from the estimate (either way)
  /// and still be picked without the user. Within [_densitySlack] kcal/100 g
  /// counts as close whatever the ratio (water, tea, light drinks). Narrow
  /// enough that dry pasta or rice (about 350) never replaces the model's
  /// cooked estimate (about 150); such products stay alternatives.
  static const double maxDensityRatio = 1.8;
  static const double _densitySlack = 20;

  /// Hits checked for the named brand before a second, branded query.
  static const int _topHits = 5;

  final ProductLookupService products;

  /// The add sheet's favorites and recents (pinned and auto), read at match
  /// time so the newest count.
  final List<FavoriteMeal> Function() favorites;

  /// Ceiling over every search of one match, all lines together.
  final Duration budget;

  @override
  Future<MealDescriptionDraft> match(DescribedMeal meal) async {
    final saved = _readFavorites();
    final deadline = ChainDeadline(budget, operation: 'describe.match');
    try {
      final lines = await Future.wait([
        for (final item in meal.items) _matchLine(item, saved, deadline),
      ]);
      return MealDescriptionDraft(meal: meal, items: lines);
    } finally {
      deadline.dispose();
    }
  }

  List<FavoriteMeal> _readFavorites() {
    try {
      return favorites();
    } on Object {
      return const <FavoriteMeal>[];
    }
  }

  /// Never throws: whatever goes wrong, the line keeps its estimate.
  Future<DraftFoodItem> _matchLine(
    DescribedFoodItem item,
    List<FavoriteMeal> saved,
    ChainDeadline deadline,
  ) async {
    final estimate = estimateCandidateFor(item);
    try {
      final hits = await _search(item, deadline);
      return _buildLine(item, estimate, saved, hits);
    } on Object {
      return DraftFoodItem(
        described: item,
        selected: estimate,
        candidates: List<DraftCandidate>.unmodifiable([estimate]),
        grams: item.grams,
      );
    }
  }

  /// The hits for [item]; empty when the search failed or ran out of time.
  /// One more query with the brand in front when a brand was named and no
  /// top hit carries it.
  Future<List<ProductSearchResult>> _search(
    DescribedFoodItem item,
    ChainDeadline deadline,
  ) async {
    final first = await _searchOnce(item.searchQuery, deadline);
    if (first == null) return const <ProductSearchResult>[];
    final brand = item.brand;
    if (brand == null ||
        first
            .take(_topHits)
            .any((hit) => _brandMatches(brand, hit.result.brand, hit.title))) {
      return first;
    }
    final branded = await _searchOnce('$brand ${item.searchQuery}', deadline);
    return [...first, ...?branded];
  }

  Future<List<ProductSearchResult>?> _searchOnce(
    String query,
    ChainDeadline deadline,
  ) async {
    if (deadline.isExpired) return null;
    try {
      return await deadline.guard(
        Future<List<ProductSearchResult>>.sync(
          () => products.searchProducts(query),
        ),
      );
    } on Object {
      return null;
    }
  }

  DraftFoodItem _buildLine(
    DescribedFoodItem item,
    DraftCandidate estimate,
    List<FavoriteMeal> saved,
    List<ProductSearchResult> hits,
  ) {
    final query = _mainTokens(item.searchQuery);
    final named = _mainTokens(item.name);
    final ranked = <_Ranked>[];
    final barcodes = <String>{};

    final recentFirst = [...saved]
      ..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    for (var i = 0; i < recentFirst.length; i++) {
      final favorite = recentFirst[i];
      final result = favorite.result;
      final fit = _maxFit(
        _favoriteFit(result, query),
        _favoriteFit(result, named),
      );
      if (fit == _Fit.none) continue;
      final candidate = _favoriteCandidate(result);
      if (candidate == null) continue;
      final barcode = candidate.barcode;
      if (barcode != null) barcodes.add(barcode);
      ranked.add(
        _rank(
          item,
          candidate,
          estimate,
          query,
          fit: fit,
          order: i,
          usual: result,
        ),
      );
    }

    final seen = <String>{};
    for (var i = 0; i < hits.length; i++) {
      final hit = hits[i];
      final key = hit.code.isNotEmpty ? hit.code : '#${_fold(hit.title)}';
      if (barcodes.contains(hit.code) || !seen.add(key)) continue;
      final fit = _fit(query, _tokens(hit.title));
      if (fit == _Fit.none) continue;
      final candidate = _productCandidate(hit);
      if (candidate == null) continue;
      ranked.add(_rank(item, candidate, estimate, query, fit: fit, order: i));
    }

    ranked.sort(_Ranked.compare);
    final selectable = ranked.where((r) => r.selectable);
    final alternatives = ranked.where((r) => !r.selectable);
    final best = selectable.isEmpty ? null : selectable.first;
    final candidates = List<DraftCandidate>.unmodifiable(
      [
        ...selectable.take(maxCandidates - 1).map((r) => r.candidate),
        estimate,
        ...alternatives.map((r) => r.candidate),
      ].take(maxCandidates),
    );
    final selected = candidates.first;
    return DraftFoodItem(
      described: item,
      selected: selected,
      candidates: candidates,
      grams: _initialGrams(item, selected, best?.usualGrams),
    );
  }

  _Ranked _rank(
    DescribedFoodItem item,
    DraftCandidate candidate,
    DraftCandidate estimate,
    Set<String> query, {
    required _Fit fit,
    required int order,
    MealAnalysisResult? usual,
  }) {
    final brand = item.brand;
    final usualGrams = usual?.estimatedGrams;
    return _Ranked(
      candidate: candidate,
      // When in doubt, an alternative: only a title that names the food may
      // be chosen without the user, and only with a plausible density.
      selectable:
          fit == _Fit.close &&
          isLoggableKcalPer100G(candidate.kcalPer100G) &&
          _closeDensity(candidate.kcalPer100G, estimate.kcalPer100G),
      close: fit == _Fit.close,
      brandMatch:
          brand != null &&
          _brandMatches(brand, candidate.brand, candidate.title),
      favorite: candidate.origin == DraftItemOrigin.favorite,
      extras: _extraTokens(query, candidate.title, candidate.brand),
      order: order,
      usualGrams: usualGrams != null && isPlausiblePortionGrams(usualGrams)
          ? usualGrams
          : null,
    );
  }

  /// A stated countable amount follows the serving size; an estimated amount
  /// with a favorite takes its usual grams; anything else keeps the model's.
  static int _initialGrams(
    DescribedFoodItem item,
    DraftCandidate selected,
    int? usualGrams,
  ) {
    final portion = portionGramsFor(item, selected);
    if (portion != null) return portion;
    if (selected.origin == DraftItemOrigin.favorite &&
        item.gramsSource == DescribedGramsSource.estimated &&
        usualGrams != null) {
      return usualGrams;
    }
    return item.grams;
  }

  static bool _closeDensity(double candidate, double estimate) {
    if ((candidate - estimate).abs() <= _densitySlack) return true;
    final low = math.min(candidate, estimate);
    final high = math.max(candidate, estimate);
    return low > 0 && high / low <= maxDensityRatio;
  }
}

class _Ranked {
  const _Ranked({
    required this.candidate,
    required this.selectable,
    required this.close,
    required this.brandMatch,
    required this.favorite,
    required this.extras,
    required this.order,
    this.usualGrams,
  });

  final DraftCandidate candidate;
  final bool selectable;

  /// The title names the food; among alternatives before related titles.
  final bool close;
  final bool brandMatch;
  final bool favorite;

  /// Title words the query does not explain; fewer is closer.
  final int extras;

  /// Recency for favorites, the source's ranking for products.
  final int order;

  /// A favorite's usual portion.
  final int? usualGrams;

  static int compare(_Ranked a, _Ranked b) {
    if (a.selectable != b.selectable) return a.selectable ? -1 : 1;
    if (a.close != b.close) return a.close ? -1 : 1;
    if (a.brandMatch != b.brandMatch) return a.brandMatch ? -1 : 1;
    if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
    final extras = a.extras.compareTo(b.extras);
    return extras != 0 ? extras : a.order.compareTo(b.order);
  }
}

// ---------------------------------------------------------------------------
// Candidates from favorites and products
// ---------------------------------------------------------------------------

/// A favorite or recent as a candidate, or null without a usable density.
DraftCandidate? _favoriteCandidate(MealAnalysisResult result) {
  final density =
      result.effectiveKcalPer100G ??
      (result.explicitZeroKcal && result.kcalPer100G == 0 ? 0.0 : null);
  if (density == null) return null;
  final grams = result.estimatedGrams;
  final serving = _serving(result);
  return DraftCandidate(
    origin: DraftItemOrigin.favorite,
    title: result.mealName,
    brand: result.brand,
    kcalPer100G: density,
    // The label's values where the favorite kept them: its rounded text
    // drifts once divided back from a small portion.
    proteinPer100G:
        result.proteinPer100G ?? _per100FromText(result.protein, grams),
    carbsPer100G: result.carbsPer100G ?? _per100FromText(result.carbs, grams),
    fatPer100G: result.fatPer100G ?? _per100FromText(result.fat, grams),
    servingGrams: serving?.grams,
    servingUnit: serving?.unit,
    barcode: _nonEmpty(result.barcode),
    // Only the measured-zero branch above yields a 0.
    explicitZeroKcal: density == 0,
  );
}

/// A search hit as a candidate, or null when its energy is unknown. A
/// measured 0 (water) stays as an alternative; it is never auto-selected.
DraftCandidate? _productCandidate(ProductSearchResult hit) {
  final result = hit.result;
  final density = hit.kcalPer100G;
  if (!isLoggableKcalPer100G(density) &&
      !(density == 0 && result.explicitZeroKcal)) {
    return null;
  }
  final per100 = hit.ingredientNutritionPer100g;
  final grams = result.estimatedGrams;
  final serving = _serving(result);
  return DraftCandidate(
    origin: DraftItemOrigin.product,
    title: hit.title,
    brand: result.brand,
    kcalPer100G: density,
    proteinPer100G:
        per100?.proteinG ??
        result.proteinPer100G ??
        _per100FromText(result.protein, grams),
    carbsPer100G:
        per100?.carbsG ??
        result.carbsPer100G ??
        _per100FromText(result.carbs, grams),
    fatPer100G:
        per100?.fatG ?? result.fatPer100G ?? _per100FromText(result.fat, grams),
    servingGrams: serving?.grams,
    servingUnit: serving?.unit,
    barcode: _nonEmpty(hit.code),
    explicitZeroKcal: density == 0 && result.explicitZeroKcal,
  );
}

/// One piece or serving of an Open Food Facts product and what it counts,
/// from the serving its note records. `fromOpenFoodFacts` sets the portion
/// to that serving, or to the 100 g base without one; a serving text with a
/// count ("2 Scheiben (50 g)") is divided by it. A plain weight ("40 g")
/// counts no unit. A bare 100 g is the reference amount, not a piece, so it
/// gives none.
({int grams, CountUnit? unit})? _serving(MealAnalysisResult result) {
  final serving = MealResultOffNote.resolve(result.portionNotes)?.serving;
  final grams = _portionOfServing(result, serving);
  if (serving == null || !isPlausiblePortionGrams(grams)) return null;
  final count = _countOf(serving);
  if (count != null && count.count > 0) {
    return (grams: clampPortionGrams(grams / count.count), unit: count.unit);
  }
  return grams == 100 ? null : (grams: grams, unit: null);
}

/// The portion `fromOpenFoodFacts` set for [serving], or 0 when that portion
/// is its 100 g base, not a piece: the serving states less than a gram
/// ("1 Stück (0,49 g)"), or names no weight at all ("1 Scheibe" without
/// `serving_quantity`). A 100 g the text does not state cannot be told
/// apart from that fallback, so it gives no piece either.
int _portionOfServing(MealAnalysisResult result, String? serving) {
  final stated = MealAnalysisResult.gramsInServingText(serving);
  if (stated != null && !isPlausiblePortionGrams(stated)) return 0;
  if (result.estimatedGrams == 100 && stated != 100) return 0;
  return result.estimatedGrams;
}

/// A stored macro text ("12,5 g", "-") per 100 g of [grams], or null.
double? _per100FromText(String text, int grams) {
  if (grams <= 0) return null;
  final match = RegExp(r'\d+(?:[.,]\d+)?').firstMatch(text);
  if (match == null) return null;
  final value = double.tryParse(match.group(0)!.replaceAll(',', '.'));
  if (value == null) return null;
  final per100 = value * 100 / grams;
  return per100.isFinite && per100 <= PlausibilityLimits.macroPer100GMax
      ? per100
      : null;
}

String? _nonEmpty(String? value) =>
    value == null || value.trim().isEmpty ? null : value;

// ---------------------------------------------------------------------------
// Text matching
// ---------------------------------------------------------------------------

String _fold(String text) => foldRecipeSearchText(text);

final RegExp _separators = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
final RegExp _digitsOnly = RegExp(r'^\d+$');

/// Words that say nothing about the food. Double-quoted: matching data, not
/// UI text.
final Set<String> _stopWords =
    ("mit und von vom der die das den dem des ein eine einer einem einen "
            "zum zur im in auf with and of the a an on")
        .split(' ')
        .toSet();

/// Endings stripped once so "Bananen" finds "Banane".
const List<String> _inflections = ["en", "er", "es", "e", "n", "s"];

List<String> _tokens(String text) =>
    _fold(text).split(_separators).where((token) => token.isNotEmpty).toList();

/// The words that identify a food: no stop words, amounts or [brand] words.
Set<String> _mainTokens(String text, {String? brand}) {
  final brandTokens = brand == null ? const <String>{} : _tokens(brand).toSet();
  return {
    for (final token in _tokens(text))
      if (token.length >= 2 &&
          !_stopWords.contains(token) &&
          !_digitsOnly.hasMatch(token) &&
          !brandTokens.contains(token))
        token,
  };
}

/// How well a title names the food a query asks for.
enum _Fit {
  /// Another food.
  none,

  /// Related, maybe the food: listed as an alternative, never chosen alone.
  loose,

  /// The food: may be chosen when its energy is plausible too.
  close,
}

_Fit _maxFit(_Fit a, _Fit b) => a.index >= b.index ? a : b;

_Fit _minFit(_Fit a, _Fit b) => a.index <= b.index ? a : b;

/// Endings that only cut or shape a food: "Hähnchenbrustfilet" is
/// "Hähnchenbrust", "Putenbrustaufschnitt" is "Putenbrust".
const Set<String> _formEndings = {
  "filet",
  "filets",
  "fillet",
  "fillets",
  "aufschnitt",
  "scheiben",
  "streifen",
  "wuerfel",
  "stuecke",
};

/// Names stores use for the same food either way ("Toast" and "Toastbrot").
const Map<String, List<String>> _sameFood = {
  "toast": ["toastbrot"],
  "toastbrot": ["toast"],
  "knaecke": ["knaeckebrot"],
  "knaeckebrot": ["knaecke"],
};

/// Query words a plain product often leaves out of its title ("Skyr" for
/// "Skyr Natur"). Without them a title is listed, never chosen.
const Set<String> _plainWords = {
  "natur",
  "naturell",
  "pur",
  "classic",
  "klassisch",
  "original",
  "plain",
};

/// What a short query word may carry and still be the same word ("Eier").
const Set<String> _shortWordEndings = {"", "e", "n", "en", "er"};

/// [token] and its forms without one ending ("bananen": "banane", "banan").
List<String> _stems(String token) => [
  token,
  for (final ending in _inflections)
    if (token.length - ending.length >= 4 && token.endsWith(ending))
      token.substring(0, token.length - ending.length),
];

/// How a title [word] names the query word [query]. Close only as the same
/// word or the same food cut ("Hähnchenbrustfilet"). Inside a compound the
/// food is in doubt, as German puts its head last: "Buttertoast" is a toast
/// but "Hafermilch" no cow's milk, and "Milchreis" or "Apfelsaft" are
/// neither milk nor apple; such words are loose, like a title word that is
/// only the head of the query ("Milch" for "Vollmilch").
_Fit _wordFit(String query, String word) {
  if (query.length < 4) {
    // Short words ("ei") only whole: inside compounds they are everywhere.
    return word.startsWith(query) &&
            _shortWordEndings.contains(word.substring(query.length))
        ? _Fit.close
        : _Fit.none;
  }
  final queryStems = _stems(query);
  final wordStems = _stems(word);
  for (final q in queryStems) {
    for (final w in wordStems) {
      if (w == q) return _Fit.close;
      if (w.startsWith(q) && _formEndings.contains(w.substring(q.length))) {
        return _Fit.close;
      }
    }
  }
  if (queryStems.any(word.contains)) return _Fit.loose;
  if (wordStems.any((w) => w.length >= 4 && query.endsWith(w))) {
    return _Fit.loose;
  }
  return _Fit.none;
}

/// [title] tokens as words, plus runs of up to four as one word, so "Butter
/// Toast" also reads "buttertoast" and "Nuss-Nougat-Creme"
/// "nussnougatcreme".
List<String> _words(List<String> title) => [
  ...title,
  for (var start = 0; start < title.length; start++)
    for (var end = start + 2; end <= title.length && end - start <= 4; end++)
      title.sublist(start, end).join(),
];

/// How well [title] (tokens) names the food of [query]: every query word
/// must be named, the weakest decides. A missing [_plainWords] word only
/// loosens; the query run together counts too ("Nussnougatcreme").
_Fit _fit(Set<String> query, List<String> title) {
  if (query.isEmpty || title.isEmpty) return _Fit.none;
  final words = _words(title);
  _Fit best(String token) {
    var fit = _Fit.none;
    for (final form in [token, ...?_sameFood[token]]) {
      for (final word in words) {
        fit = _maxFit(fit, _wordFit(form, word));
        if (fit == _Fit.close) return fit;
      }
    }
    return fit;
  }

  final plain = query.where(_plainWords.contains).toSet();
  final required = plain.length == query.length
      ? query
      : query.difference(plain);
  var fit = _Fit.close;
  for (final token in required) {
    fit = _minFit(fit, best(token));
  }
  for (final token in query.difference(required)) {
    if (best(token) != _Fit.close) fit = _minFit(fit, _Fit.loose);
  }
  return query.length > 1 ? _maxFit(fit, best(query.join())) : fit;
}

/// Products and product favorites as a search hit; a scan, recipe or manual
/// favorite must name the same food both ways ("Toast Hawaii" is not
/// "Toast").
_Fit _favoriteFit(MealAnalysisResult favorite, Set<String> query) {
  final own = _mainTokens(favorite.mealName, brand: favorite.brand);
  final forward = _fit(query, own.toList());
  if (forward == _Fit.none || _nonEmpty(favorite.barcode) != null) {
    return forward;
  }
  return _minFit(forward, _fit(own, query.toList()));
}

/// [tokens] as words for whole-word matches, then as one run so "Hafer
/// Drink" also holds "haferdrink".
String _haystack(Iterable<String> tokens) =>
    '${tokens.join(' ')} ${tokens.join()}';

/// Whether every token of [query] appears in [haystack]. Short tokens must
/// match a whole word. Brands only: a brand inside a longer name is that
/// brand.
bool _covers(Set<String> query, String haystack) =>
    query.isNotEmpty && query.every((token) => _coveredBy(token, haystack));

bool _coveredBy(String token, String haystack) {
  if (token.length < 4) {
    return RegExp(
      '(^| )${RegExp.escape(token)}(e|n|en|er)?( |\$)',
    ).hasMatch(haystack);
  }
  return _stems(token).any(haystack.contains);
}

bool _brandMatches(String brand, String? candidateBrand, String title) =>
    _covers(
      _mainTokens(brand),
      _haystack(_tokens('${candidateBrand ?? ''} $title')),
    );

/// Title words that name no query word closely, outside the candidate's
/// brand and stop words: fewer is closer ("Reis" before "Milchreis").
int _extraTokens(Set<String> query, String title, String? brand) =>
    _mainTokens(title, brand: brand)
        .where(
          (word) => !query.any(
            (token) => [
              token,
              ...?_sameFood[token],
            ].any((form) => _wordFit(form, word) == _Fit.close),
          ),
        )
        .length;
