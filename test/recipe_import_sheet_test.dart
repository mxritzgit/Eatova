import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/models/fitness_recipe.dart';
import 'package:eatova/src/models/recipe_import_result.dart';
import 'package:eatova/src/screens/recipes/recipe_import_nutrition.dart';
import 'package:eatova/src/screens/recipes/recipe_import_sheet.dart';
import 'package:eatova/src/screens/recipes/recipes_screen.dart';
import 'package:eatova/src/services/recipe_import_service.dart';
import 'package:eatova/src/services/recipe_save_result.dart';
import 'package:eatova/src/services/sync_error_messages.dart';
import 'package:eatova/src/widgets/design/design.dart';
import 'package:eatova/src/widgets/shared/plan_limit_notice.dart';

import 'support/harness.dart';

const _source = 'https://www.tiktok.com/@cook/video/123';
const _bowl = RecipeImportCandidate(
  id: 'bowl',
  title: 'Chicken bowl',
  ingredients: '100 g rice\n200 g chicken',
  preparation: 'Cook rice. Fry chicken. Serve together.',
  portion: '1 bowl',
);
const _vegan = RecipeImportCandidate(
  id: 'vegan',
  title: 'Tofu bowl',
  variantLabel: 'Vegan',
  ingredients: '100 g rice\n200 g tofu',
  preparation: 'Cook rice. Fry tofu. Serve together.',
  portion: '1 bowl',
);
const _pasta = RecipeImportCandidate(
  id: 'pasta',
  title: 'Tomato pasta',
  ingredients: '100 g pasta\n100 g tomatoes',
  preparation: 'Boil pasta. Cook sauce. Combine.',
);
const _ready = RecipeImportResult(
  status: RecipeImportStatus.ready,
  candidates: [_bowl],
  sourceUrl: _source,
);
const _multiple = RecipeImportResult(
  status: RecipeImportStatus.ready,
  candidates: [_bowl, _vegan, _pasta],
  sourceUrl: _source,
);

class _Service implements RecipeImportService {
  _Service(this.respond);
  final Future<RecipeImportResult> Function(String) respond;
  final List<String> inputs = [];
  final List<String> locales = [];

  @override
  Future<RecipeImportResult> extract(String text, {required String locale}) {
    inputs.add(text);
    locales.add(locale);
    return respond(text);
  }
}

Future<void> _open(
  WidgetTester tester, {
  required RecipeImportService service,
  required Future<SyncDelivery> Function(FitnessRecipe) save,
  String initialText = _source,
  bool Function()? sessionIsCurrent,
  bool Function(String)? isSaved,
  Locale locale = const Locale('en'),
  bool settle = true,
  bool reducedMotion = true,
}) async {
  await pumpLocalized(
    tester,
    Builder(
      builder: (context) => TextButton(
        onPressed: () => showRecipeImportSheet(
          context: context,
          service: service,
          onSave: save,
          initialText: initialText,
          sessionIsCurrent: sessionIsCurrent ?? () => true,
          isSaved: isSaved,
        ),
        child: const Text('Open import'),
      ),
    ),
    surfaceSize: const Size(390, 844),
    locale: locale,
    reducedMotion: reducedMotion,
  );
  await tester.tap(find.text('Open import'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.enterText(finder, text);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('explicit source zero stays known while missing macros are corrected', (tester) async {
    const candidate = RecipeImportCandidate(id: 'zero', title: 'Zero recipe',
      ingredients: 'Water', preparation: '', caloriesKcal: 0, fatG: 0, nutritionBasisUnclear: true);
    final saved = <FitnessRecipe>[];
    await _open(tester,
      service: _Service((_) async => const RecipeImportResult(status: RecipeImportStatus.ready, candidates: [candidate])),
      save: (r) async { saved.add(r); return SyncDelivery.delivered; });
    await _tap(tester, 'recipe-import-correct-nutrition');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('recipe-create-kcal'))).controller!.text, '0');
    await _enter(tester, 'recipe-create-protein', '0');
    await _enter(tester, 'recipe-create-carbs', '0');
    await _tap(tester, 'recipe-edit-confirm-nutrition-basis');
    await _tap(tester, 'recipe-create-save');
    expect(saved, isEmpty);
    await _tap(tester, 'recipe-import-save');
    expect(saved.single.canLogServings(1), isTrue);
    expect(saved.single.toMealResultForServings(1).caloriesKcal, 0);
  });

  testWidgets('nutrition correction changes only the draft until explicit import save', (tester) async {
    final candidate = RecipeImportCandidate.fromJson({
      'id': 'kaiserschmarrn', 'title': 'Kaiserschmarrn', 'description': 'Caption recipe',
      'ingredients': '100 g flour', 'preparation': 'Fry slowly.', 'servings': 2,
      'ingredients_basis': 'per_recipe', 'portion': '2 portions',
      'calories_kcal': 650, 'protein_g': null, 'carbs_g': null, 'fat_g': 20,
      'nutrition_basis': 'unspecified', 'nutrition_estimated': false,
      'nutrition_conflicts': ['protein_g'],
    });
    final saved = <FitnessRecipe>[];
    await _open(tester,
      service: _Service((_) async => RecipeImportResult(status: RecipeImportStatus.ready, candidates: [candidate], sourceUrl: _source)),
      save: (recipe) async { saved.add(recipe); return SyncDelivery.queuedOffline; },
    );
    await _tap(tester, 'recipe-import-correct-nutrition');
    for (final key in ['name', 'ingredients', 'portion', 'grams', 'photo-camera', 'photo-gallery', 'structured', 'description', 'preparation']) {
      expect(find.byKey(ValueKey('recipe-create-$key')), findsNothing);
    }
    String text(String key) => tester.widget<TextField>(find.byKey(ValueKey('recipe-create-$key'))).controller!.text;
    expect(text('kcal'), '650');
    expect(text('fat'), '20');
    expect(text('protein'), isEmpty);
    expect(text('carbs'), isEmpty);
    expect(tester.widget<PrimaryActionButton>(find.byKey(const ValueKey('recipe-create-save'))).onTap, isNull);
    await _tap(tester, 'recipe-edit-confirm-nutrition-basis');
    expect(tester.widget<PrimaryActionButton>(find.byKey(const ValueKey('recipe-create-save'))).onTap, isNull);
    await _tap(tester, 'recipe-edit-confirm-nutrition-basis');
    // Values below are an explicit user correction, never inferred by the app.
    await _enter(tester, 'recipe-create-protein', '47');
    await _enter(tester, 'recipe-create-carbs', '68');
    expect(tester.widget<PrimaryActionButton>(find.byKey(const ValueKey('recipe-create-save'))).onTap, isNull);
    await _tap(tester, 'recipe-edit-confirm-nutrition-basis');
    await _tap(tester, 'recipe-create-save');
    expect(saved, isEmpty);
    expect(find.byKey(const ValueKey('recipe-create-sheet')), findsNothing);
    expect(find.text('47 g'), findsOneWidget);
    expect(find.text('68 g'), findsOneWidget);
    await _tap(tester, 'recipe-import-save');
    final recipe = FitnessRecipe.fromRow(saved.single.toRow());
    expect(recipe.slug, candidate.stableSlug(_source));
    expect(recipe.ingredients, candidate.ingredients);
    expect(recipe.preparation, candidate.preparation);
    expect(recipe.description, contains(_source));
    expect(recipe.batchServings, 2);
    expect(recipe.ingredientsBasis, RecipeIngredientsBasis.perRecipe);
    expect(recipe.imageAsset, isEmpty);
    expect(recipe.nutritionConflicts, isEmpty);
    expect(recipe.hasPendingNutrition, isFalse);
    expect(recipe.toMealResultForServings(2).caloriesKcal, 1300);
  });

  testWidgets('cancelled nutrition correction preserves original conflict draft', (tester) async {
    final candidate = RecipeImportCandidate.fromJson({
      'id': 'conflict', 'title': 'Caption recipe', 'ingredients': '100 g flour', 'preparation': '',
      'calories_kcal': 650, 'protein_g': null, 'carbs_g': null, 'fat_g': 20,
      'nutrition_basis': 'unspecified', 'nutrition_estimated': false,
      'nutrition_conflicts': ['protein_g'],
    });
    final saved = <FitnessRecipe>[];
    await _open(tester,
      service: _Service((_) async => RecipeImportResult(status: RecipeImportStatus.ready, candidates: [candidate])),
      save: (recipe) async { saved.add(recipe); return SyncDelivery.delivered; },
    );
    await _tap(tester, 'recipe-import-correct-nutrition');
    await _enter(tester, 'recipe-create-protein', '47');
    await _tap(tester, 'recipe-create-close');
    await _tap(tester, 'discard-changes-confirm');
    expect(saved, isEmpty);
    expect(find.text('47 g'), findsNothing);
    await _tap(tester, 'recipe-import-save');
    expect(saved.single.nutritionConflicts, ['protein_g']);
    expect(saved.single.displayNutrition.proteinG, isNull);
    expect(saved.single.displayNutrition.carbsG, isNull);
    expect(saved.single.canLogServings(1), isFalse);
  });

  testWidgets('account switch during draft correction never saves or applies late result', (tester) async {
    var current = true;
    var saves = 0;
    await _open(tester, service: _Service((_) async => _ready),
      sessionIsCurrent: () => current,
      save: (_) async { saves++; return SyncDelivery.delivered; });
    await _tap(tester, 'recipe-import-correct-nutrition');
    for (final pair in {'kcal': '650', 'protein': '47', 'carbs': '68', 'fat': '20'}.entries) {
      await _enter(tester, 'recipe-create-${pair.key}', pair.value);
    }
    current = false;
    await _tap(tester, 'recipe-create-save');
    expect(saves, 0);
    expect(find.byKey(const ValueKey('recipe-edit-save-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('recipe-create-sheet')), findsOneWidget);
  });

  testWidgets('conflicting caption names the conflict and missing macro before basis confirmation', (tester) async {
    final candidate = RecipeImportCandidate.fromJson({
      'id': 'kaiserschmarrn', 'title': 'Kaiserschmarrn',
      'ingredients': '100 g flour', 'preparation': '', 'servings': 2,
      'calories_kcal': 650, 'protein_g': null, 'carbs_g': null, 'fat_g': 20,
      'nutrition_basis': 'unspecified', 'nutrition_estimated': false,
      'nutrition_conflicts': ['protein_g'],
    });
    await _open(tester,
      service: _Service((_) async => RecipeImportResult(status: RecipeImportStatus.ready, candidates: [candidate])),
      save: (_) async => SyncDelivery.delivered,
    );
    expect(find.text('650'), findsOneWidget);
    expect(find.text('20 g'), findsOneWidget);
    expect(find.textContaining('Conflicting caption values: Protein.'), findsOneWidget);
    expect(find.textContaining('Missing values: Carbs.'), findsOneWidget);
    expect(find.text('The values have been imported. Before logging, confirm how many servings they cover.'), findsNothing);
  });

  testWidgets('verified batch preview scales ingredients while editor and save retain source; an empty title blocks the save', (tester) async {
    const candidate = RecipeImportCandidate(
      id: 'mince', title: 'Mince pockets', ingredients: '800 g mince',
      preparation: 'Bake at 180 C for 20 minutes.', portion: '4 portions',
      servings: 4, ingredientsBasis: RecipeIngredientsBasis.perRecipe,
      caloriesKcal: 350, proteinG: 30, carbsG: 25, fatG: 10,
    );
    final saved = <FitnessRecipe>[];
    await _open(tester,
      service: _Service((_) async => const RecipeImportResult(status: RecipeImportStatus.ready, candidates: [candidate])),
      save: (recipe) async { saved.add(recipe); return SyncDelivery.queuedOffline; },
    );
    expect(saved, isEmpty);
    expect(find.textContaining('200 g mince'), findsOneWidget);
    await _tap(tester, 'recipe-import-edit');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('recipe-import-edit-ingredients'))).controller!.text, '800 g mince');
    await _enter(tester, 'recipe-import-edit-title', ' ');
    await _tap(tester, 'recipe-import-save');
    expect(saved, isEmpty);
    expect(find.text(enL10n.recipeImportRequiredFields), findsOneWidget);
    await _enter(tester, 'recipe-import-edit-title', 'Renamed mince');
    await _tap(tester, 'recipe-import-save');
    expect(saved.single.ingredients, '800 g mince');
    expect(saved.single.batchServings, 4);
    expect(saved.single.ingredientProjectionForServings(1).text, '200 g mince');
  });

  testWidgets(
    'whole-dessert server values remain visible through preview and save',
    (tester) async {
      final response = RecipeImportResult.fromJson(
        jsonDecode(
              File(
                'test/fixtures/recipe_import/whole_dessert.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>,
      );
      final saved = <FitnessRecipe>[];
      await _open(
        tester,
        service: _Service((_) async => response),
        save: (recipe) async {
          saved.add(recipe);
          return SyncDelivery.delivered;
        },
      );
      for (final value in ['326', '32 g', '31 g', '7 g']) {
        expect(find.text(value), findsOneWidget);
      }
      expect(find.text('—'), findsNothing);
      expect(find.text('per portion'), findsNothing);
      await _tap(tester, 'recipe-import-save');
      final restored = FitnessRecipe.fromRow(saved.single.toRow());
      expect(restored.displayNutrition.caloriesKcal, 326);
      expect(restored.displayNutrition.proteinG, 32);
      expect(restored.displayNutrition.carbsG, 31);
      expect(restored.displayNutrition.fatG, 7);
      expect(
        restored.displayCategories,
        isNot(contains(recipeNutritionPendingCategory)),
      );
      expect(restored.hasUnclearNutritionBasis, isTrue);
      expect(restored.canLogServings(1), isFalse);
      final confirmed = restored.withConfirmedNutritionBasis(1);
      expect(confirmed.canLogServings(1), isTrue);
      expect(confirmed.toMealResultForServings(1).caloriesKcal, 326);
    },
  );

  testWidgets('preview and saved edit retain each known macro independently', (
    tester,
  ) async {
    const partial = RecipeImportCandidate(
      id: 'partial',
      title: 'Hot Pockets',
      ingredients: '500 g quark',
      preparation: 'Mix and bake.',
      caloriesKcal: 358,
      proteinG: 32,
      fatG: 0,
    );
    final saved = <FitnessRecipe>[];
    await _open(
      tester,
      service: _Service(
        (_) async => const RecipeImportResult(
          status: RecipeImportStatus.ready,
          candidates: [partial],
        ),
      ),
      save: (recipe) async {
        saved.add(recipe);
        return SyncDelivery.delivered;
      },
    );
    expect(find.text('358'), findsOneWidget);
    expect(find.text('32 g'), findsOneWidget);
    expect(find.text('0 g'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    await _tap(tester, 'recipe-import-save');
    expect(saved.single.displayNutrition.proteinG, 32);
    expect(saved.single.canLogServings(1), isFalse);
    await pumpLocalized(
      tester,
      RecipeDetailScreen(
        recipe: saved.single,
        onAddMeal: (_, __) {},
        onEdit: (recipe) async {
          saved.add(recipe);
          return RecipeSaveResult.detached(recipe, SyncDelivery.delivered);
        },
      ),
      locale: const Locale('en'),
      surfaceSize: const Size(390, 844),
    );
    await _tap(tester, 'recipe-detail-edit');
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('recipe-create-protein')),
          )
          .controller!
          .text,
      '32',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('recipe-create-carbs')))
          .controller!
          .text,
      isEmpty,
    );
    await _enter(tester, 'recipe-create-name', 'Saved pocket');
    await _tap(tester, 'recipe-create-save');
    expect(saved.last.displayNutrition.proteinG, 32);
    expect(saved.last.displayNutrition.carbsG, isNull);
  });

  testWidgets(
    'unstated nutrition basis requires deliberate confirmation before diary use',
    (tester) async {
      const unknownBasis = RecipeImportCandidate(
        id: 'basis',
        title: 'Bowl',
        ingredients: '250 g quark',
        preparation: '',
        caloriesKcal: 350,
        proteinG: 30,
        carbsG: 40,
        fatG: 10,
        nutritionBasisUnclear: true,
      );
      final saved = <FitnessRecipe>[];
      final recipe = unknownBasis.toRecipe(
        slug: 'basis',
        sourceLabel: 'Source',
      );
      await pumpLocalized(
        tester,
        RecipeDetailScreen(
          recipe: recipe,
          onAddMeal: (_, __) {},
          onEdit: (updated) async {
            saved.add(updated);
            return RecipeSaveResult.detached(updated, SyncDelivery.delivered);
          },
        ),
        locale: const Locale('en'),
        surfaceSize: const Size(390, 844),
      );
      expect(recipe.canLogServings(1), isFalse);
      await _tap(tester, 'recipe-detail-edit');
      await _tap(tester, 'recipe-edit-confirm-nutrition-basis');
      await _tap(tester, 'recipe-create-save');
      expect(saved.single.hasUnclearNutritionBasis, isFalse);
      expect(saved.single.canLogServings(1), isTrue);
      expect(saved.single.displayNutrition.proteinG, 30);
    },
  );

  testWidgets(
    'several recipes need an explicit choice each, without another extraction',
    (tester) async {
      final saved = <FitnessRecipe>[];
      final service = _Service((_) async => _multiple);
      await _open(
        tester,
        service: service,
        save: (recipe) async {
          saved.add(recipe);
          return SyncDelivery.delivered;
        },
      );
      expect(find.byKey(const ValueKey('recipe-import-save')), findsNothing);
      for (final id in ['bowl', 'vegan', 'pasta']) {
        expect(
          find.byKey(ValueKey('recipe-import-candidate-$id')),
          findsOneWidget,
        );
      }
      await _tap(tester, 'recipe-import-candidate-vegan');
      expect(saved, isEmpty);
      await _tap(tester, 'recipe-import-save');
      expect(saved.map((recipe) => recipe.title), ['Tofu bowl']);
      expect(saved.single.ingredients, isNot(contains('chicken')));
      expect(find.byKey(const ValueKey('recipe-import-sheet')), findsOneWidget);
      final added = tester.widget<InkWell>(
        find.byKey(const ValueKey('recipe-import-candidate-vegan')),
      );
      expect(added.onTap, isNull);
      await _tap(tester, 'recipe-import-candidate-pasta');
      final scroll = tester.widget<SingleChildScrollView>(
        find.byKey(const ValueKey('recipe-import-sheet')),
      );
      expect(scroll.controller!.offset, 0);
      expect(saved, hasLength(1));
      await _tap(tester, 'recipe-import-save');
      expect(saved.map((recipe) => recipe.title), [
        'Tofu bowl',
        'Tomato pasta',
      ]);
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('recipe-import-candidate-bowl')),
            )
            .onTap,
        isNotNull,
      );
      expect(service.inputs, [_source]);
      await _tap(tester, 'recipe-import-done');
      expect(saved, hasLength(2));
      expect(find.byKey(const ValueKey('recipe-import-sheet')), findsNothing);
    },
  );

  testWidgets('changing the source protects edited import candidates', (
    tester,
  ) async {
    final service = _Service((_) async => _multiple);
    await _open(
      tester,
      service: service,
      save: (_) async => fail('No recipe was confirmed'),
    );
    await _tap(tester, 'recipe-import-candidate-bowl');
    await _tap(tester, 'recipe-import-edit');
    await _enter(tester, 'recipe-import-edit-title', 'Edited bowl');
    await _tap(tester, 'recipe-import-finish-editing');
    await _tap(tester, 'recipe-import-back');
    await _tap(tester, 'recipe-import-change-text');
    await _tap(tester, 'recipe-import-keep-editing');
    expect(find.text('Edited bowl'), findsOneWidget);
    await _tap(tester, 'recipe-import-change-text');
    await _tap(tester, 'recipe-import-discard');
    expect(find.byKey(const ValueKey('recipe-import-input')), findsOneWidget);
    expect(service.inputs, [_source]);
  });

  testWidgets('single recipe is only persisted on explicit confirmation', (
    tester,
  ) async {
    final saved = <FitnessRecipe>[];
    final service = _Service((_) async => _ready);
    await _open(
      tester,
      service: service,
      save: (recipe) async {
        saved.add(recipe);
        return SyncDelivery.delivered;
      },
    );
    expect(saved, isEmpty);
    expect(find.text('Chicken bowl'), findsOneWidget);
    expect(service.locales, ['en']);
    await _tap(tester, 'recipe-import-save');
    expect(saved, hasLength(1));
    expect(saved.single.title, 'Chicken bowl');
    expect(saved.single.description, contains(_source));
    expect(saved.single.hasPendingNutrition, isTrue);
    expect(saved.single.canLogServings(1), isFalse);
    expect(find.byKey(const ValueKey('recipe-import-sheet')), findsNothing);
  });

  testWidgets('closing preview does not save a recipe', (tester) async {
    var saves = 0;
    await _open(
      tester,
      service: _Service((_) async => _ready),
      save: (_) async {
        saves++;
        return SyncDelivery.delivered;
      },
    );
    await _tap(tester, 'recipe-import-close');
    expect(saves, 0);
    expect(find.byKey(const ValueKey('recipe-import-sheet')), findsNothing);
  });

  testWidgets(
    'missing caption preserves link and accepts pasted fallback text',
    (tester) async {
      final service = _Service(
        (text) async => text == _source
            ? const RecipeImportResult(
                status: RecipeImportStatus.needsText,
                sourceUrl: _source,
              )
            : _ready,
      );
      await _open(
        tester,
        service: service,
        save: (_) async => SyncDelivery.delivered,
      );
      expect(find.textContaining('usable ingredient list'), findsOneWidget);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('recipe-import-input')),
      );
      expect(field.controller!.text, _source);
      await _enter(
        tester,
        'recipe-import-input',
        '$_source\n100 g rice. Cook and serve.',
      );
      expect(find.text(enL10n.recipeImportNeedsText), findsNothing);
      await _tap(tester, 'recipe-import-analyze');
      expect(service.inputs, [
        _source,
        '$_source\n100 g rice. Cook and serve.',
      ]);
      expect(find.text('Chicken bowl'), findsOneWidget);
    },
  );

  testWidgets(
    'unavailable import can retry without exposing exception details',
    (tester) async {
      var attempts = 0;
      final service = _Service((_) async {
        if (attempts++ == 0) {
          throw const RecipeImportException(RecipeImportFailure.unavailable);
        }
        return _ready;
      });
      await _open(
        tester,
        service: service,
        save: (_) async => SyncDelivery.delivered,
      );
      expect(find.textContaining('currently unavailable'), findsOneWidget);
      expect(find.textContaining('RecipeImportException'), findsNothing);
      await _tap(tester, 'recipe-import-analyze');
      expect(service.inputs, [_source, _source]);
      expect(find.text('Chicken bowl'), findsOneWidget);
    },
  );

  testWidgets('the spent Free pool names its reset, without an upgrade', (
    tester,
  ) async {
    final reset = DateTime.utc(2026, 10, 26);
    String body(String scope) => jsonEncode({
      'error': 'ai_budget_exhausted',
      'scope': scope,
      'resetAt': reset.toIso8601String(),
    });
    // Every other scope stays the shared-capacity outage.
    expect(
      () => parseRecipeImportResponse(429, body('all')),
      throwsA(
        isA<RecipeImportException>().having(
          (error) => error.failure,
          'failure',
          RecipeImportFailure.unavailable,
        ),
      ),
    );
    await _open(
      tester,
      service: _Service(
        (_) async => parseRecipeImportResponse(429, body('free')),
      ),
      save: (_) async => SyncDelivery.delivered,
    );
    final error = find.byKey(const ValueKey('recipe-import-error'));
    expect(
      tester.widget<Text>(error).data,
      lookupAppLocalizations(const Locale('en')).planFreePoolExhausted(
        planLimitClockLabel(tester.element(error), reset),
      ),
    );
    expect(find.byKey(const ValueKey('plan-limit-upgrade')), findsNothing);
  });

  testWidgets('too much recipe content asks for single recipes, not a retry', (
    tester,
  ) async {
    final service = _Service(
      (_) async =>
          throw const RecipeImportException(RecipeImportFailure.sourceTooLong),
    );
    await _open(
      tester,
      service: service,
      save: (_) async => SyncDelivery.delivered,
    );
    expect(find.textContaining('one at a time'), findsOneWidget);
    expect(
      find.textContaining(RegExp('try again', caseSensitive: false)),
      findsNothing,
    );
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('recipe-import-input')),
    );
    expect(field.controller!.text, _source);

    // The unchanged text would fail the same paid way: no retry offer.
    final analyze = find.byKey(const ValueKey('recipe-import-analyze'));
    expect(
      find.descendant(of: analyze, matching: find.text('Find recipe')),
      findsOneWidget,
    );
    expect(tester.widget<PrimaryActionButton>(analyze).onTap, isNull);
    await _tap(tester, 'recipe-import-analyze');
    expect(service.inputs, [_source]);

    // A changed text can be sent again; the same text is blocked once more.
    await _enter(tester, 'recipe-import-input', 'Bowl\n100 g rice');
    expect(find.text(enL10n.recipeImportSourceTooLong), findsNothing);
    expect(tester.widget<PrimaryActionButton>(analyze).onTap, isNotNull);
    expect(
      find.descendant(of: analyze, matching: find.text('Find recipe')),
      findsOneWidget,
    );
    await _tap(tester, 'recipe-import-analyze');
    expect(service.inputs, [_source, 'Bowl\n100 g rice']);
    expect(tester.widget<PrimaryActionButton>(analyze).onTap, isNull);
  });

  testWidgets(
    'session change during extraction cannot expose or save its result',
    (tester) async {
      final completion = Completer<RecipeImportResult>();
      var current = true;
      var saves = 0;
      await _open(
        tester,
        service: _Service((_) => completion.future),
        sessionIsCurrent: () => current,
        settle: false,
        save: (_) async {
          saves++;
          return SyncDelivery.delivered;
        },
      );
      expect(
        find.byKey(const ValueKey('recipe-import-loading')),
        findsOneWidget,
      );
      current = false;
      completion.complete(_ready);
      await tester.pumpAndSettle();
      expect(find.textContaining('sign-in changed'), findsOneWidget);
      expect(find.text('Chicken bowl'), findsNothing);
      expect(find.byKey(const ValueKey('recipe-import-save')), findsNothing);
      expect(saves, 0);
    },
  );

  for (final reduced in [true, false]) {
    testWidgets(
      'reading pulse ${reduced ? 'holds still under' : 'runs without'} '
      'reduced motion',
      (tester) async {
        final completion = Completer<RecipeImportResult>();
        await _open(
          tester,
          service: _Service((_) => completion.future),
          save: (_) async => SyncDelivery.delivered,
          settle: false,
          reducedMotion: reduced,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(
          find.byKey(const ValueKey('recipe-import-loading')),
          findsOneWidget,
        );
        expect(
          tester.binding.transientCallbackCount,
          reduced ? 0 : greaterThan(0),
        );
        completion.complete(_ready);
        await tester.pumpAndSettle();
        expect(find.text('Chicken bowl'), findsOneWidget);
      },
    );
  }

  testWidgets('session change before confirmation blocks the save callback', (
    tester,
  ) async {
    var current = true;
    var saves = 0;
    await _open(
      tester,
      service: _Service((_) async => _ready),
      sessionIsCurrent: () => current,
      save: (_) async {
        saves++;
        return SyncDelivery.delivered;
      },
    );
    current = false;
    await _tap(tester, 'recipe-import-save');
    expect(saves, 0);
    expect(find.textContaining('sign-in changed'), findsOneWidget);
  });

  testWidgets('save failure keeps draft and retries with the same identity', (
    tester,
  ) async {
    final attempts = <FitnessRecipe>[];
    await _open(
      tester,
      service: _Service((_) async => _ready),
      save: (recipe) async {
        attempts.add(recipe);
        if (attempts.length == 1) throw StateError('private backend details');
        return SyncDelivery.queuedOffline;
      },
    );
    await _tap(tester, 'recipe-import-save');
    expect(find.byKey(const ValueKey('recipe-import-sheet')), findsOneWidget);
    expect(find.textContaining('private backend details'), findsNothing);
    expect(tester.widget<SoftPillButton>(find.byKey(
      const ValueKey('recipe-import-correct-nutrition'),
    )).onTap, isNull);
    await _tap(tester, 'recipe-import-save');
    expect(attempts, hasLength(2));
    expect(attempts[0].slug, attempts[1].slug);
  });

  testWidgets('editing ingredients clears now stale nutrition before saving', (
    tester,
  ) async {
    const known = RecipeImportCandidate(
      id: 'bowl',
      title: 'Chicken bowl',
      ingredients: '200 g chicken',
      preparation: 'Fry chicken.',
      portion: '1 plate',
      caloriesKcal: 330,
      proteinG: 50,
      carbsG: 0,
      fatG: 10,
      estimatedGrams: 200,
    );
    final saved = <FitnessRecipe>[];
    await _open(
      tester,
      service: _Service(
        (_) async => const RecipeImportResult(
          status: RecipeImportStatus.ready,
          candidates: [known],
          sourceUrl: _source,
        ),
      ),
      save: (recipe) async {
        saved.add(recipe);
        return SyncDelivery.delivered;
      },
    );
    await _tap(tester, 'recipe-import-edit');
    await _enter(tester, 'recipe-import-edit-ingredients', '200 g tofu');
    expect(saved, isEmpty);
    await _tap(tester, 'recipe-import-save');
    expect(saved.single.ingredients, '200 g tofu');
    expect(saved.single.hasPendingNutrition, isTrue);
    expect(saved.single.canLogServings(1), isFalse);
    expect(saved.single.description, contains(_source));
  });

  testWidgets(
    'edited import keeps its own content identity on a repeated share',
    (tester) async {
      final saved = <FitnessRecipe>[];
      Future<SyncDelivery> save(FitnessRecipe recipe) async {
        saved.add(recipe);
        return SyncDelivery.delivered;
      }

      await _open(
        tester,
        service: _Service((_) async => _ready),
        save: save,
        isSaved: (slug) => saved.any((recipe) => recipe.slug == slug),
      );
      await _tap(tester, 'recipe-import-edit');
      await _enter(tester, 'recipe-import-edit-ingredients', '200 g tofu');
      await _tap(tester, 'recipe-import-save');
      expect(saved.single.ingredients, '200 g tofu');

      await _open(
        tester,
        service: _Service((_) async => _ready),
        save: save,
        isSaved: (slug) => saved.any((recipe) => recipe.slug == slug),
      );
      await _tap(tester, 'recipe-import-save');
      expect(saved, hasLength(2));
      expect(saved.last.ingredients, _bowl.ingredients);
      expect(saved.first.slug, isNot(saved.last.slug));
    },
  );

  testWidgets('edited import retry keeps the first attempted identity', (
    tester,
  ) async {
    final attempts = <FitnessRecipe>[];
    await _open(
      tester,
      service: _Service((_) async => _ready),
      save: (recipe) async {
        attempts.add(recipe);
        if (attempts.length == 1) throw StateError('receipt lost');
        return SyncDelivery.delivered;
      },
    );
    await _tap(tester, 'recipe-import-edit');
    await _enter(tester, 'recipe-import-edit-ingredients', '200 g tofu');
    await _tap(tester, 'recipe-import-save');
    expect(find.byKey(const ValueKey('recipe-import-sheet')), findsOneWidget);
    expect(
      tester
          .widget<SoftPillButton>(
            find.byKey(const ValueKey('recipe-import-edit')),
          )
          .onTap,
      isNull,
    );
    await _tap(tester, 'recipe-import-save');
    expect(attempts, hasLength(2));
    expect(attempts.first.slug, attempts.last.slug);
    expect(attempts.first.ingredients, attempts.last.ingredients);
    expect(attempts.last.toRow(), attempts.first.toRow());
    expect(attempts.first.slug, isNot(_bowl.stableSlug(_source)));
  });

  testWidgets('duplicate shared recipe cannot overwrite an existing recipe', (
    tester,
  ) async {
    var saves = 0;
    await _open(
      tester,
      service: _Service((_) async => _ready),
      isSaved: (slug) => slug == _bowl.stableSlug(_source),
      save: (_) async {
        saves++;
        return SyncDelivery.delivered;
      },
    );
    await _tap(tester, 'recipe-import-save');
    expect(
      find.text('This recipe is already saved in your recipes.'),
      findsOneWidget,
    );
    expect(saves, 0);
  });

  testWidgets('save remains single flight and cannot dismiss while writing', (
    tester,
  ) async {
    final completion = Completer<SyncDelivery>();
    var saves = 0;
    await _open(
      tester,
      service: _Service((_) async => _ready),
      save: (_) {
        saves++;
        return completion.future;
      },
    );
    final button = find.byKey(const ValueKey('recipe-import-save'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
    expect(saves, 1);
    final close = tester.widget<IconButton>(
      find.byKey(const ValueKey('recipe-import-close')),
    );
    expect(close.onPressed, isNull);
    await tester.binding.handlePopRoute();
    expect(find.byKey(const ValueKey('recipe-import-sheet')), findsOneWidget);
    final reminder = showModalBottomSheet<double>(
      context: tester.element(button),
      builder: (_) => const Text('Weigh in'),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    completion.complete(SyncDelivery.delivered);
    await tester.pumpAndSettle();
    expect(find.text('Weigh in'), findsOneWidget);
    Navigator.of(tester.element(find.text('Weigh in'))).pop(72.5);
    await tester.pumpAndSettle();
    expect(await reminder, 72.5);
    expect(find.byKey(const ValueKey('recipe-import-sheet')), findsNothing);
    expect(find.text('Open import'), findsOneWidget);
  });

  testWidgets('manual pasted draft asks before discarding', (tester) async {
    await _open(
      tester,
      service: _Service((_) async => _ready),
      initialText: '',
      save: (_) async => SyncDelivery.delivered,
    );
    await _enter(tester, 'recipe-import-input', 'A recipe draft');
    await _tap(tester, 'recipe-import-close');
    expect(find.byKey(const ValueKey('recipe-import-discard')), findsOneWidget);
    await _tap(tester, 'recipe-import-discard');
    expect(find.byKey(const ValueKey('recipe-import-sheet')), findsNothing);
  });

  void mockClipboard(WidgetTester tester, Future<Object?> Function() read) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData' ? read() : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }

  testWidgets('paste fills the empty input and only then hides itself', (
    tester,
  ) async {
    mockClipboard(tester, () async => <String, Object?>{'text': _source});
    final service = _Service((_) async => _ready);
    await _open(
      tester,
      service: service,
      initialText: '',
      save: (_) async => SyncDelivery.delivered,
    );
    expect(service.inputs, isEmpty);
    await _tap(tester, 'recipe-import-paste');
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('recipe-import-input')),
    );
    expect(field.controller!.text, _source);
    expect(find.byKey(const ValueKey('recipe-import-paste')), findsNothing);
    // Pasting alone never sends anything; the user still decides.
    expect(service.inputs, isEmpty);
    await _tap(tester, 'recipe-import-analyze');
    expect(service.inputs, [_source]);
  });

  // The service and the Edge Function count UTF-16 code units; a grapheme
  // cap would let emoji-heavy text through that the request then refuses.
  testWidgets('paste caps at 20000 UTF-16 units without splitting a pair', (
    tester,
  ) async {
    mockClipboard(
      tester,
      () async => <String, Object?>{'text': 'a${'\u{1F600}' * 15000}'},
    );
    final service = _Service((_) async => _ready);
    await _open(
      tester,
      service: service,
      initialText: '',
      save: (_) async => SyncDelivery.delivered,
    );
    await _tap(tester, 'recipe-import-paste');
    final text = tester
        .widget<TextField>(find.byKey(const ValueKey('recipe-import-input')))
        .controller!
        .text;
    // 'a' plus 9999 emoji; the 10000th would need units 20000 and 20001.
    expect(text.length, 19999);
    expect(text, 'a${'\u{1F600}' * 9999}');
    await _tap(tester, 'recipe-import-analyze');
    expect(service.inputs.single.length, lessThanOrEqualTo(20000));
  });

  testWidgets('typed input caps at 20000 UTF-16 units', (tester) async {
    await _open(
      tester,
      service: _Service((_) async => _ready),
      initialText: '',
      save: (_) async => SyncDelivery.delivered,
    );
    await _enter(tester, 'recipe-import-input', '\u{1F600}' * 10001);
    final text = tester
        .widget<TextField>(find.byKey(const ValueKey('recipe-import-input')))
        .controller!
        .text;
    expect(text, '\u{1F600}' * 10000);
  });

  testWidgets('text typed while the clipboard is read is kept', (
    tester,
  ) async {
    final reading = Completer<Object?>();
    mockClipboard(tester, () => reading.future);
    await _open(
      tester,
      service: _Service((_) async => _ready),
      initialText: '',
      save: (_) async => SyncDelivery.delivered,
    );
    await tester.tap(find.byKey(const ValueKey('recipe-import-paste')));
    await tester.pump();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('recipe-import-input')),
    );
    field.controller!.text = 'my own recipe';
    reading.complete(<String, Object?>{'text': _source});
    await tester.pumpAndSettle();
    expect(field.controller!.text, 'my own recipe');
  });

  testWidgets('an unreadable clipboard leaves the input empty and quiet', (
    tester,
  ) async {
    mockClipboard(
      tester,
      () async => throw PlatformException(code: 'unavailable'),
    );
    await _open(
      tester,
      service: _Service((_) async => _ready),
      initialText: '',
      save: (_) async => SyncDelivery.delivered,
    );
    await _tap(tester, 'recipe-import-paste');
    expect(tester.takeException(), isNull);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('recipe-import-input')))
          .controller!
          .text,
      isEmpty,
    );
    expect(find.byKey(const ValueKey('recipe-import-paste')), findsOneWidget);
  });

  testWidgets(
    'preview lists ingredients and numbered steps without caption markers',
    (tester) async {
      const candidate = RecipeImportCandidate(
        id: 'steps',
        title: 'Overnight oats',
        ingredients: '- 50 g oats\n• 150 g skyr',
        preparation: '1. Mix oats and skyr.\n2) Add 1.5 dl milk.\n\nChill.',
        caloriesKcal: 320,
        proteinG: 24,
        carbsG: 38,
        fatG: 6,
      );
      await _open(
        tester,
        service: _Service(
          (_) async => const RecipeImportResult(
            status: RecipeImportStatus.ready,
            candidates: [candidate],
            sourceUrl: _source,
          ),
        ),
        save: (_) async => SyncDelivery.delivered,
      );
      expect(find.text('50 g oats'), findsOneWidget);
      expect(find.text('150 g skyr'), findsOneWidget);
      expect(find.text('Mix oats and skyr.'), findsOneWidget);
      expect(find.text('Add 1.5 dl milk.'), findsOneWidget);
      expect(find.text('Chill.'), findsOneWidget);
      for (final number in ['1', '2', '3']) {
        expect(find.text(number), findsOneWidget, reason: 'step $number');
      }
      // The carbs tile names the macro; the bare "C" was unreadable.
      expect(find.text('Carbs'), findsOneWidget);
      expect(find.text('C'), findsNothing);
    },
  );

  testWidgets('a single preparation paragraph stays one paragraph', (
    tester,
  ) async {
    await _open(
      tester,
      service: _Service((_) async => _ready),
      save: (_) async => SyncDelivery.delivered,
    );
    expect(find.text(_bowl.preparation), findsOneWidget);
    expect(find.text('1'), findsNothing);
  });

  testWidgets('source pill names the host and reveals the full source', (
    tester,
  ) async {
    await _open(
      tester,
      service: _Service((_) async => _multiple),
      save: (_) async => SyncDelivery.delivered,
    );
    expect(find.text('tiktok.com'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('recipe-import-source-details')),
      findsNothing,
    );
    await _tap(tester, 'recipe-import-source');
    expect(
      tester
          .widget<SelectableText>(
            find.byKey(const ValueKey('recipe-import-source-details')),
          )
          .data,
      _source,
    );
    await _tap(tester, 'recipe-import-source');
    expect(
      find.byKey(const ValueKey('recipe-import-source-details')),
      findsNothing,
    );
  });

  testWidgets(
    'imported unknown nutrition stays blank and blocks partial correction',
    (tester) async {
      final longSource = '$_source?ref=${'a' * 1100}';
      final recipe = _bowl
          .copyWith(description: 'd' * 1200)
          .toRecipe(
            slug: _bowl.stableSlug(_source),
            sourceUrl: longSource,
            sourceLabel: 'Source',
          );
      final saved = <FitnessRecipe>[];
      await pumpLocalized(
        tester,
        RecipeDetailScreen(
          recipe: recipe,
          onAddMeal: (_, __) {},
          onEdit: (updated) async {
            saved.add(updated);
            return RecipeSaveResult.detached(updated, SyncDelivery.delivered);
          },
        ),
        locale: const Locale('en'),
        surfaceSize: const Size(390, 844),
      );
      await _tap(tester, 'recipe-detail-edit');
      for (final field in ['kcal', 'grams', 'protein', 'carbs', 'fat']) {
        expect(
          tester
              .widget<TextField>(find.byKey(ValueKey('recipe-create-$field')))
              .controller!
              .text,
          isEmpty,
        );
      }
      await _enter(tester, 'recipe-create-name', 'My imported bowl');
      await _tap(tester, 'recipe-create-save');
      expect(saved.single.hasPendingNutrition, isTrue);
      expect(saved.single.description.length, greaterThan(2000));
      expect(saved.single.description, contains(longSource));
      await _tap(tester, 'recipe-detail-edit');
      await _enter(tester, 'recipe-create-kcal', '450');
      await _enter(tester, 'recipe-create-grams', '300');
      final save = tester.widget<PrimaryActionButton>(
        find.byKey(const ValueKey('recipe-create-save')),
      );
      expect(save.onTap, isNull);
      await _enter(tester, 'recipe-create-protein', '30');
      await _enter(tester, 'recipe-create-carbs', '45');
      await _enter(tester, 'recipe-create-fat', '12');
      await _tap(tester, 'recipe-create-save');
      expect(saved.last.hasPendingNutrition, isFalse);
      expect(saved.last.canLogServings(1), isTrue);
      expect(saved.last.caloriesKcal, 450);
    },
  );

  testWidgets('nutrition tile labels meet AA contrast in both themes', (
    tester,
  ) async {
    // The macro tones are marker colours: on their own tinted tile they reach
    // only 3.4-4.0:1 in light mode, short of AA for 12 px labels.
    const candidate = RecipeImportCandidate(
      id: 'tiles',
      title: 'Tiles',
      ingredients: '100 g rice',
      preparation: '',
      caloriesKcal: 500,
      proteinG: 30,
      carbsG: 60,
      fatG: 12,
    );
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        designHarness(
          const RecipeImportNutrition(candidate: candidate),
          brightness: brightness,
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Carbs'), findsOneWidget);
      expectTextStaysVisible(tester, minRatio: 4.5);
    }
  });

  testWidgets('a fractional yield reads with the locale decimal separator', (
    tester,
  ) async {
    const candidate = RecipeImportCandidate(
      id: 'half',
      title: 'Ofenpfannkuchen',
      ingredients: '3 Eier\n150 ml Milch',
      preparation: '',
      servings: 2.5,
    );
    await _open(
      tester,
      service: _Service(
        (_) async => const RecipeImportResult(
          status: RecipeImportStatus.ready,
          candidates: [candidate],
        ),
      ),
      save: (_) async => SyncDelivery.delivered,
      locale: const Locale('de'),
    );
    expect(find.text('Kochportionen insgesamt: 2,5'), findsOneWidget);
    expect(find.textContaining('2.5'), findsNothing);
  });
}
