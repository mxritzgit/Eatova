part of 'recipes_screen.dart';

// ---------------------------------------------------------------------------
// Slot picker sheet: asks for the MealSlot after the add tap.
//
// Keeps the portion draft visible until its local transaction commits.
// ---------------------------------------------------------------------------
class _MealSlotPickerSheet extends StatefulWidget {
  const _MealSlotPickerSheet({required this.recipe, required this.onSave});

  final FitnessRecipe recipe;
  final Future<bool> Function(MealSlot slot, double servings) onSave;

  @override
  State<_MealSlotPickerSheet> createState() => _MealSlotPickerSheetState();
}

/// What the chosen servings log, in the recipe summary's wording
/// ("480 kcal · 36 g protein").
String _resultSummary(MealAnalysisResult result, AppLocalizations l10n) =>
    _keepFiguresTogether(
      '${_kcalNumber(result.caloriesKcal.toDouble(), l10n)} kcal · '
      '${result.resolvedProtein(l10n)} ${l10n.recipesHeroProteinUnit}',
    );

class _MealSlotPickerSheetState extends State<_MealSlotPickerSheet> {
  double? _servings = 1;
  bool _saving = false;
  FitnessRecipe get recipe => widget.recipe;

  MealAnalysisResult? _selectedResult(AppLocalizations l10n) {
    if (_servings == null || !recipe.canLogServings(_servings!)) return null;
    try {
      return recipe.toMealResultForServings(_servings!, l10n);
    } on FormatException {
      return null;
    }
  }

  Future<void> _save(MealSlot slot) async {
    if (_saving || _servings == null) return;
    final servings = _servings!;
    setState(() => _saving = true);
    final saved = await widget.onSave(slot, servings);
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved) finishOwnRoute(context, (slot: slot, servings: servings));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    final result = _selectedResult(l10n);
    const slots = <MealSlot>[
      MealSlot.breakfast,
      MealSlot.lunch,
      MealSlot.dinner,
      MealSlot.snack,
    ];

    return PopScope(
      canPop: !_saving,
      child: SafeArea(
        top: false,
        // Four rows plus the header exceed the sheet height at 2x text scale.
        child: SingleChildScrollView(
          child: Padding(
            key: const ValueKey('recipe-meal-picker-sheet'),
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SheetHandle(
                  onDismiss: _saving ? null : () => Navigator.maybePop(context),
                ),
                // A one-line title centres on the close ring.
                SheetHeader(
                  title: l10n.recipesWhenToLogTitle,
                  onClose: () => Navigator.of(context).pop(),
                  closeEnabled: !_saving,
                  padding: EdgeInsets.zero,
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.recipePortionSheetIntro,
                  style: AppType.ui(14, color: t.ink2, height: 1.45),
                ),
                const SizedBox(height: 20),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: t.brandSurface,
                    borderRadius: BorderRadius.circular(rCard),
                  ),
                  child: RecipePhotoRow(
                    recipe: recipe,
                    photoWidth: 76,
                    photoHeight: 82,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          recipe.displayTitle(l10n),
                          style: AppType.display(
                            18,
                            color: t.onBrandSurface,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          result == null
                              ? _recipeSummary(recipe, l10n)
                              : _resultSummary(result, l10n),
                          style: AppType.ui(13, color: t.ink2, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                IgnorePointer(
                  ignoring: _saving,
                  child: RecipePortionSelector(
                    onChanged: (value) => setState(() => _servings = value),
                  ),
                ),
                if (result == null) ...[
                  const SizedBox(height: 12),
                  Text(
                    recipe.hasUnclearNutritionBasis
                        ? l10n.recipeImportBasisHint
                        : recipe.hasPendingNutrition
                        ? l10n.recipeImportNutritionPendingHint
                        : l10n.recipeEditCannotLog,
                    key: const ValueKey('recipe-log-unavailable'),
                    style: AppType.ui(14, color: t.ink2, height: 1.4),
                  ),
                ],
                const SizedBox(height: 18),
                for (var i = 0; i < slots.length; i++) ...[
                  _MealSlotButton(
                    slot: slots[i],
                    onTap: result == null || _saving
                        ? null
                        : () => _save(slots[i]),
                  ),
                  if (i != slots.length - 1) const SizedBox(height: 9),
                ],
                const SizedBox(height: 12),
                SoftPillButton(
                  key: const ValueKey('recipe-meal-picker-cancel'),
                  label: l10n.commonCancel,
                  onTap: _saving ? null : () => Navigator.of(context).pop(),
                  tone: SoftPillTone.quiet,
                  expand: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MealSlotButton extends StatelessWidget {
  const _MealSlotButton({required this.slot, required this.onTap});

  final MealSlot slot;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final label = slot.label(context.l10n);
    final style = AppType.ui(16, weight: FontWeight.w600, color: t.ink);
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Opacity(
        opacity: onTap == null ? 0.45 : 1,
        child: Material(
          color: t.surf,
          borderRadius: BorderRadius.circular(rControl),
          child: InkWell(
            key: ValueKey('recipe-meal-picker-${slot.name}'),
            onTap: onTap,
            borderRadius: BorderRadius.circular(rControl),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(rControl),
              ),
              child: Row(
                children: [
                  SlotIconTile(slot: slot),
                  const SizedBox(width: 12),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) => Text(
                        label,
                        style: style,
                        textScaler: AppType.wholeWordScaler(
                          context,
                          text: label,
                          style: style,
                          scaler: MediaQuery.textScalerOf(context),
                          maxWidth: box.maxWidth,
                          minScaleFactor: 1,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: kSpace8),
                  Icon(
                    AppIcons.add,
                    color: t.accentText,
                    size: AppIconSize.standard,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
