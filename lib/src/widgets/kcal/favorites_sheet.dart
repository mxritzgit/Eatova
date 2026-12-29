import 'dart:async';

import 'package:flutter/material.dart';

import '../common/persistence_action.dart';

import '../../l10n/l10n.dart';
import '../../models/favorite_meal.dart';
import '../../models/logged_meal.dart';
import '../../models/meal_analysis_result.dart';
import '../../services/favorites_view.dart';
import '../../theme/app_tokens.dart';
import '../../theme/meal_slot_style.dart';
import '../common/app_snack.dart';
import '../common/motion.dart';
import '../design/design.dart';
import 'edit_meal_sheet.dart' show UpdateFavorite;
import 'food_glyphs.dart';
import 'manual_meal_sheet.dart';
import 'meal_suggestion_item.dart';
import 'saved_meal_presentation.dart';

// Favorites sheet (feature 2026-08-27): every pinned favorite, searchable,
// stacked above the add-meal sheet.
//
// Own sheet instead of an inline section: the add-meal sheet shows one
// "Favorites" row that opens this one (since 2026-10-03 no inline top 3), so
// search and recents stay within reach. The slot is not choosable here
// — the add-meal sheet's current slot is passed straight through to `onAdd`.
// The heart is the only way to remove a row (no X), and removal is mirrored
// locally while the parent store does the real toggle.

/// Opens the favorites sheet above the add-meal sheet. Completes with true
/// when the user left the empty sheet to search for food instead.
Future<bool?> showFavoritesSheet(
  BuildContext context, {
  required List<FavoriteMeal> favorites,
  required MealSlot slot,
  required FutureOr<String> Function(MealAnalysisResult result, MealSlot slot)
  onAdd,
  required PersistValueChanged<MealAnalysisResult> onUnpin,
  PersistValueChanged<MealAnalysisResult>? onRepin,
  UpdateFavorite? onEdit,
  Map<String, int> useCounts = const <String, int>{},
}) {
  return showEatovaSheet<bool>(
    context,
    FavoritesSheet(
      favorites: favorites,
      slot: slot,
      onAdd: onAdd,
      onUnpin: onUnpin,
      onRepin: onRepin,
      onEdit: onEdit,
      useCounts: useCounts,
    ),
  );
}

class FavoritesSheet extends StatefulWidget {
  const FavoritesSheet({
    super.key,
    required this.favorites,
    required this.slot,
    required this.onAdd,
    required this.onUnpin,
    this.onRepin,
    this.onEdit,
    this.useCounts = const <String, int>{},
  });

  /// The full store list (pinned + auto-recents); only pinned rows are shown.
  final List<FavoriteMeal> favorites;

  /// The slot chosen in the add-meal sheet; only passed on to [onAdd].
  final MealSlot slot;

  /// Same contract as `AddMealSheet.onAdd`; returns the logged meal id.
  final FutureOr<String> Function(MealAnalysisResult result, MealSlot slot)
  onAdd;

  /// The parent toggles the store; the row disappears here locally.
  final PersistValueChanged<MealAnalysisResult> onUnpin;

  /// Pins the result again: the undo of an unpin. An unpin can drop the row
  /// from the store entirely (the recents cap), and a scan or manual
  /// favorite cannot be found again. Null shows no undo.
  final PersistValueChanged<MealAnalysisResult>? onRepin;

  /// "Bearbeiten": saves changed name and values into the favorite without
  /// logging it. Null hides the action.
  final UpdateFavorite? onEdit;

  /// Logs per favorite id for the "Frequent" order ([favoriteUseCounts]).
  final Map<String, int> useCounts;

  @override
  State<FavoritesSheet> createState() => _FavoritesSheetState();
}

class _FavoritesSheetState extends State<FavoritesSheet> {
  /// Dwell time of the green check — display logic, not motion, so it
  /// deliberately bypasses `motionDuration`.
  static const Duration _justAddedFadeDelay = Duration(seconds: 2);

  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  /// Ids unpinned in this sheet; derived from `widget.favorites` on every
  /// build so a parent rebuild cannot resurrect a removed row.
  final Set<String> _unpinnedIds = <String>{};

  String? _expandedItemKey;
  FavoriteSort _sort = FavoriteSort.recent;

  /// Bumped per sort change: keys the faded-in list, unique even when the
  /// same order comes back within the fade.
  int _sortGeneration = 0;
  final Set<String> _justAddedKeys = <String>{};
  final Map<String, Timer> _justAddedTimers = <String, Timer>{};

  @override
  void dispose() {
    for (final timer in _justAddedTimers.values) {
      timer.cancel();
    }
    _justAddedTimers.clear();
    _searchController.dispose();
    super.dispose();
  }

  /// Edits saved in this sheet, by row id: the new result and the key the
  /// store returned for undo. Like the unpins, they lie
  /// over the list the sheet was opened with.
  final Map<String, ({MealAnalysisResult result, String storedId})> _edits =
      {};

  List<FavoriteMeal> get _pinned => [
    for (final f in pinnedFavoritesByRecency(widget.favorites))
      if (!_unpinnedIds.contains(f.id))
        switch (_edits[f.id]) {
          final edit? => f.copyWith(result: edit.result),
          null => f,
        },
  ];

  static String _itemKey(FavoriteMeal favorite) => 'favorite:${favorite.id}';

  void _toggleExpanded(String key) {
    setState(() => _expandedItemKey = _expandedItemKey == key ? null : key);
  }

  final Set<String> _savingItems = {};

  Future<void> _handleAdd(String itemKey, MealAnalysisResult result) async {
    // Same last guard as AddMealSheet._handleAdd: legacy rows with the
    // "0 = unknown" sentinel stay visible but unloggable; a measured 0
    // (explicitZeroKcal) passes.
    if (result.caloriesKcal <= 0 && !result.explicitZeroKcal) {
      showAppSnack(
        context,
        context.l10n.foodSuggestionWithoutCaloriesMessage,
        icon: AppIcons.error,
        tone: SnackTone.error,
        duration: kSnackError,
      );
      return;
    }

    if (!_savingItems.add(itemKey)) return;
    final saved = await tryPersistChange(context, () async {
      await widget.onAdd(result, widget.slot);
    });
    _savingItems.remove(itemKey);
    if (!saved || !mounted) return;
    final l10n = context.l10n;
    showAppSnack(
      context,
      l10n.commonKcalAddedToSlot(result.caloriesKcal, widget.slot.label(l10n)),
      icon: AppIcons.filled(AppIcons.checkCircle),
    );
    setState(() {
      if (_expandedItemKey == itemKey) _expandedItemKey = null;
      _justAddedKeys.add(itemKey);
    });
    _justAddedTimers.remove(itemKey)?.cancel();
    _justAddedTimers[itemKey] = Timer(_justAddedFadeDelay, () {
      _justAddedTimers.remove(itemKey);
      if (!mounted) return;
      setState(() => _justAddedKeys.remove(itemKey));
    });
  }

  Future<void> _handleUnpin(FavoriteMeal favorite) async {
    final savingKey = 'unpin:${favorite.id}';
    if (!_savingItems.add(savingKey)) return;
    final saved = await tryPersistChange(
      context,
      () => widget.onUnpin(favorite.result),
    );
    _savingItems.remove(savingKey);
    if (!saved || !mounted) return;
    final key = _itemKey(favorite);
    _justAddedTimers.remove(key)?.cancel();
    setState(() {
      _unpinnedIds.add(favorite.id);
      _justAddedKeys.remove(key);
      if (_expandedItemKey == key) _expandedItemKey = null;
    });
    final onRepin = widget.onRepin;
    showAppSnack(
      context,
      context.l10n.commonFavoriteRemoved,
      icon: AppIcons.favorite,
      tone: SnackTone.neutral,
      action: onRepin == null
          ? null
          : SnackBarAction(
              label: context.l10n.commonUndo,
              onPressed: () => unawaited(_undoUnpin(favorite, onRepin)),
            ),
    );
  }

  /// Pins [favorite] again and brings its row back.
  Future<void> _undoUnpin(
    FavoriteMeal favorite,
    PersistValueChanged<MealAnalysisResult> onRepin,
  ) async {
    if (!mounted) return;
    final savingKey = 'unpin:${favorite.id}';
    if (!_savingItems.add(savingKey)) return;
    final saved = await tryPersistChange(
      context,
      () => onRepin(favorite.result),
    );
    _savingItems.remove(savingKey);
    if (!saved || !mounted) return;
    setState(() => _unpinnedIds.remove(favorite.id));
  }

  /// "Bearbeiten": name and values in the manual form, prefilled; saving
  /// changes the favorite without logging it. The snack offers an undo.
  Future<void> _handleEdit(FavoriteMeal favorite) async {
    final onEdit = widget.onEdit;
    if (onEdit == null) return;
    final rowId = favorite.id;
    final before = favorite.result;
    final storedId = _edits[rowId]?.storedId ?? rowId;
    String? newId;
    final edited = await showManualMealSheet(
      context,
      initial: before,
      barcode: before.barcode,
      onSave: (result) async {
        newId = await onEdit(storedId, result);
      },
    );
    final savedId = newId;
    if (edited == null || savedId == null || !mounted) return;
    setState(() {
      _edits[rowId] = (
        result: FavoriteMeal.keepImage(edited, before),
        storedId: savedId,
      );
      _expandedItemKey = null;
    });
    showAppSnack(
      context,
      context.l10n.foodFavoriteSaved,
      icon: AppIcons.filled(AppIcons.checkCircle),
      action: SnackBarAction(
        label: context.l10n.commonUndo,
        onPressed: () => unawaited(_undoEdit(rowId, before)),
      ),
    );
  }

  /// Puts the values from before the edit back.
  Future<void> _undoEdit(String rowId, MealAnalysisResult before) async {
    final onEdit = widget.onEdit;
    final edit = _edits[rowId];
    if (onEdit == null || edit == null || !mounted) return;
    final savingKey = 'edit:$rowId';
    if (!_savingItems.add(savingKey)) return;
    String? restoredId;
    final saved = await tryPersistChange(context, () async {
      restoredId = await onEdit(edit.storedId, before);
    });
    _savingItems.remove(savingKey);
    final id = restoredId;
    if (!saved || id == null || !mounted) return;
    setState(() => _edits[rowId] = (result: before, storedId: id));
  }

  void _onQueryChanged(String value) => setState(() => _query = value);

  void _clearQuery() {
    _searchController.clear();
    _onQueryChanged('');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    final pinned = _pinned;
    final visible = filterFavoritesByQuery(
      sortFavorites(
        pinned,
        _sort,
        useCounts: widget.useCounts,
        nameOf: (favorite) => mealTitleAndBrand(favorite.result, l10n).$1,
      ),
      _query,
    );
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    // showEatovaSheet supplies handle, keyboard inset and the height cap; this
    // is only the inside: header, search, capped scroll area, no footer.
    final body = Column(
      key: const ValueKey('favorites-sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The same title and count line as the add sheet's Favorites row
        // that opened this sheet.
        SheetHeader(
          title: l10n.foodSectionFavorites,
          titleKey: const ValueKey('favorites-sheet-title'),
          subtitle: pinned.isEmpty
              ? null
              : l10n.foodFavoritesEntryCount(pinned.length),
          onClose: () => Navigator.of(context).maybePop(),
          closeKey: const ValueKey('favorites-sheet-close'),
          closeTooltip: l10n.commonClose,
          padding: const EdgeInsets.fromLTRB(20, 4, 18, 0),
        ),
        // Nothing to filter without pinned rows: the field would only mislead.
        if (pinned.isNotEmpty) ...[
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _SearchField(
              controller: _searchController,
              hasQuery: _query.isNotEmpty,
              onChanged: _onQueryChanged,
              onClear: _clearQuery,
            ),
          ),
        ],
        Flexible(
          child: SingleChildScrollView(
            key: const ValueKey('favorites-sheet-scroll'),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            child: maybeAnimatedSize(
              context,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeInOut,
              alignment: Alignment.topCenter,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Ordering one row is no choice. In the scroll area, not
                  // the fixed head: at 2x text with the keyboard up the head
                  // would leave the list no room.
                  if (pinned.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: _SortChips(
                        sort: _sort,
                        onChanged: (sort) => setState(() {
                          _sort = sort;
                          _sortGeneration++;
                          _expandedItemKey = null;
                        }),
                      ),
                    ),
                  // Where an add lands: the slot's own tile and name, as
                  // on the Food tab.
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        SlotIconTile(slot: widget.slot, size: 28),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            l10n.foodFavoritesForSlot(widget.slot.label(l10n)),
                            key: const ValueKey('favorites-sheet-slot-context'),
                            style: AppType.ui(
                              14,
                              weight: FontWeight.w700,
                              color: t.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // A new order fades in instead of rows jumping places.
                  // The old one leaves at once: no stale row stays visible
                  // over the new one a tap would reach.
                  AnimatedSwitcher(
                    duration: motionDuration(context, kMotionEnter),
                    switchInCurve: kMotionCurve,
                    layoutBuilder: (current, _) =>
                        current ?? const SizedBox.shrink(),
                    child: KeyedSubtree(
                      key: ValueKey(_sortGeneration),
                      child: _buildList(pinned, visible),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
    // SnackHost: adds and unpins keep the sheet open, so their toasts must
    // land inside it, above the scrim (review F3-02).
    // Protect the whole sheet, including its toast strip, from the home
    // indicator. The strip must not count this inset a second time.
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: MediaQuery.removeViewPadding(
        context: context,
        removeBottom: true,
        child: SnackHost(
          measureToast: true,
          minPinnedHeight: kSheetMinHeight,
          child: body,
        ),
      ),
    );
  }

  Widget _buildList(List<FavoriteMeal> pinned, List<FavoriteMeal> visible) {
    final l10n = context.l10n;
    if (pinned.isEmpty) {
      // Not "Close" (the X already says that): the way forward is to find
      // a meal worth a heart, so this hands back to the add sheet's search.
      return CalmState(
        key: const ValueKey('favorites-sheet-empty'),
        card: true,
        icon: AppIcons.favorite,
        text: l10n.foodFavoritesEmptyHint,
        actions: [
          SoftPillButton(
            key: const ValueKey('favorites-sheet-empty-search'),
            label: l10n.foodFavoritesEmptySearchAction,
            icon: AppIcons.search,
            onTap: () => Navigator.of(context).maybePop(true),
          ),
        ],
      );
    }
    if (visible.isEmpty) {
      return CalmState(
        key: const ValueKey('favorites-sheet-no-match'),
        card: true,
        icon: AppIcons.searchOff,
        text: l10n.foodFavoritesNoMatchHint,
        actions: [
          SoftPillButton(
            key: const ValueKey('favorites-sheet-no-match-clear'),
            label: l10n.recipesSearchClearTooltip,
            icon: AppIcons.close,
            onTap: _clearQuery,
          ),
        ],
      );
    }
    return SavedMealCollection(
      dividerInset: kSavedMealDividerInset,
      expandedIndex: visible.indexWhere((f) => _expandedItemKey == _itemKey(f)),
      children: [for (var i = 0; i < visible.length; i++) _item(visible[i], i)],
    );
  }

  Widget _item(FavoriteMeal favorite, int index) {
    final key = _itemKey(favorite);
    return MealSuggestionItem(
      key: ValueKey('favorites-sheet-item-$index'),
      savedPresentation: true,
      result: favorite.result,
      expanded: _expandedItemKey == key,
      justAdded: _justAddedKeys.contains(key),
      onTap: () => _toggleExpanded(key),
      onAdd: (result) => _handleAdd(key, result),
      addButtonKey: ValueKey('favorites-sheet-add-$index'),
      isFavorite: true,
      onToggleFavorite: (_) => _handleUnpin(favorite),
      favoriteButtonKey: ValueKey('favorites-sheet-fav-$index'),
      quickAddSlotLabel: widget.slot.label(context.l10n),
      quickAddKey: ValueKey('favorites-sheet-quick-$index'),
      onEdit: widget.onEdit == null ? null : () => _handleEdit(favorite),
      editButtonKey: ValueKey('favorites-sheet-edit-$index'),
    );
  }
}

/// Borderless pill on a [FieldCapsule] (rest `field`, focus `fieldFocus`; no
/// hairline, no focus ring). Local filter only — no network, no debounce.
///
/// The add sheet's search capsule without its submit button: 54 px, the
/// food search glyph on the 18 px inset, tinted accent while focused.
class _SearchField extends StatefulWidget {
  const _SearchField({
    required this.controller,
    required this.hasQuery,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final bool hasQuery;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() => setState(() {});

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return FieldCapsule(
      focusNode: _focus,
      shape: SheetFieldShape.pill,
      // Minimum, not fixed: at textScaler 2.0 the hint needs more and a fixed
      // height let it hang out of the capsule (safe-area test 2026-08-27).
      constraints: const BoxConstraints(minHeight: 54),
      padding: EdgeInsets.zero,
      child: Row(
        children: [
          const SizedBox(width: 18),
          FoodGlyphIcon(
            FoodGlyph.search,
            // Grows with the query text instead of shrinking beside it.
            size: scaledWidth(context, 20),
            color: _focus.hasFocus ? t.accentText : t.ink2,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              key: const ValueKey('favorites-sheet-search'),
              controller: widget.controller,
              focusNode: _focus,
              // App-wide rule: discrete blinking, no continuous fade repaint.
              cursorOpacityAnimates: false,
              cursorColor: t.accent,
              onChanged: widget.onChanged,
              textInputAction: TextInputAction.search,
              style: AppType.ui(14, weight: FontWeight.w600, color: t.ink),
              decoration: InputDecoration(
                hintText: narrowWithLargeText(context)
                    ? context.l10n.foodSearchButtonTooltip
                    : context.l10n.foodFavoritesSearchHint,
                hintStyle: AppType.ui(
                  14,
                  weight: FontWeight.w500,
                  color: t.ink2,
                ),
                isCollapsed: true,
                // Null the theme borders explicitly: the global
                // inputDecorationTheme carries a hairline and focus ring.
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: const EdgeInsets.symmetric(vertical: 16),
              ),
            ),
          ),
          if (widget.hasQuery)
            Padding(
              padding: const EdgeInsets.only(right: 5),
              child: AppIconButton(
                key: const ValueKey('favorites-sheet-search-clear'),
                icon: AppIcons.close,
                // Not "Delete": next to a favorites list it reads as "remove
                // favorite". The recipes search key says exactly what this
                // does.
                semanticLabel: context.l10n.recipesSearchClearTooltip,
                tone: IconButtonTone.plain,
                size: IconButtonSize.compact,
                onTap: widget.onClear,
              ),
            )
          else
            const SizedBox(width: 18),
        ],
      ),
    );
  }
}

/// "Recent · Frequent · A–Z": the order of the list, one selection like every
/// chip bar in the app.
class _SortChips extends StatelessWidget {
  const _SortChips({required this.sort, required this.onChanged});

  final FavoriteSort sort;
  final ValueChanged<FavoriteSort> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final chips = <(FavoriteSort, String, String)>[
      (
        FavoriteSort.recent,
        l10n.foodFavoritesSortRecent,
        'favorites-sheet-sort-recent',
      ),
      (
        FavoriteSort.frequent,
        l10n.foodFavoritesSortFrequent,
        'favorites-sheet-sort-frequent',
      ),
      (
        FavoriteSort.alphabetical,
        l10n.foodFavoritesSortAlphabetical,
        'favorites-sheet-sort-alphabetical',
      ),
    ];
    // One line that scrolls sideways: at large text the chips keep their
    // height instead of wrapping into a block.
    return Semantics(
      container: true,
      label: l10n.foodFavoritesSortLabel,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        child: Row(
          children: [
            for (final (i, (value, label, key)) in chips.indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              FilterChipPill(
                key: ValueKey(key),
                label: label,
                selected: sort == value,
                onTap: () {
                  if (sort != value) onChanged(value);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
