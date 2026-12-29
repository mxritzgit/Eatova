import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../models/fitness_recipe.dart';
import '../../services/sync_error_messages.dart';
import '../../services/user_recipe_reads.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/common/app_snack.dart';
import '../../widgets/common/motion.dart';
import '../../widgets/design/design.dart';
import '../../widgets/recipes/recipe_sections.dart';

typedef RecipeHistoryLoader =
    Future<RecipeHistoryPage> Function({String? slug, int? beforeRevision});
typedef RecipeVersionRestorer =
    Future<SyncDelivery> Function(
      FitnessRecipe recipe, {
      required int expectedRevision,
    });

/// The account timeline also exposes deleted recipes, which have no detail page.
class RecipeHistoryScreen extends StatefulWidget {
  const RecipeHistoryScreen({
    super.key,
    required this.loadHistory,
    required this.restoreVersion,
    required this.isSessionCurrent,
    this.slug,
  });

  final RecipeHistoryLoader loadHistory;
  final RecipeVersionRestorer restoreVersion;
  final bool Function() isSessionCurrent;
  final String? slug;

  @override
  State<RecipeHistoryScreen> createState() => _RecipeHistoryScreenState();
}

class _RecipeHistoryScreenState extends State<RecipeHistoryScreen> {
  final _versions = <RecipeVersion>[];
  bool _loading = false;
  bool _answered = false;
  Object? _error;
  int? _next;
  int? _restoring;

  /// True while the fresh head loads, before the dialog asks: the tapped
  /// pill says it is checking, so a slow read does not look frozen.
  bool _checkingHead = false;

  /// Set once the dialog is confirmed: only then does the pill say
  /// "Restoring…"; before, the user has approved nothing.
  bool _restoreConfirmed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _current => mounted && widget.isSessionCurrent();

  // The closing transition keeps the history mounted after a back tap.
  bool get _onHistory =>
      _current && ModalRoute.of(context)?.isCurrent == true;

  Future<void> _load() async {
    if (!_current || _loading || (_answered && _next == null)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.loadHistory(
        slug: widget.slug,
        beforeRevision: _next,
      );
      if (!mounted || !widget.isSessionCurrent()) return;
      setState(() {
        _versions.addAll(page.versions);
        _next = page.nextBefore;
        _answered = true;
      });
    } catch (error) {
      if (_current) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _restore(RecipeVersion version) async {
    if (!_current || _restoring != null || !version.hasRecipeContent) return;
    setState(() {
      _restoring = version.revision;
      _checkingHead = true;
    });
    try {
      // A timeline cursor is historical. Confirmation binds to a fresh head;
      // a later concurrent edit is handled by the store's CAS conflict policy.
      final head = await widget.loadHistory(slug: version.recipe.slug);
      if (!mounted || !_onHistory) return;
      final expected = head.currentRevision;
      if (expected == null) throw StateError('Recipe head is unavailable');
      setState(() => _checkingHead = false);
      final l10n = context.l10n;
      final confirm = await showEatovaDialog<bool>(
        context: context,
        builder: (context) => EatovaConfirmDialog(
          title: l10n.recipeHistoryRestore,
          body: l10n.recipeHistoryRestoreConfirm(
            version.recipe.displayTitle(l10n),
          ),
          icon: AppIcons.restore,
          confirmLabel: l10n.recipeHistoryRestore,
          cancelLabel: l10n.commonCancel,
          confirmKey: const ValueKey('recipe-history-confirm'),
          onConfirm: () => Navigator.pop(context, true),
          onCancel: () => Navigator.pop(context, false),
        ),
      );
      if (confirm != true || !_onHistory) return;
      setState(() => _restoreConfirmed = true);
      final delivery = await widget.restoreVersion(
        version.recipe,
        expectedRevision: expected,
      );
      if (!mounted || !widget.isSessionCurrent()) return;
      finishOwnRoute(context, delivery);
    } catch (error) {
      if (mounted && _onHistory) {
        showAppSnack(
          context,
          directSyncErrorMessage(error, context.l10n),
          tone: SnackTone.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _restoring = null;
          _checkingHead = false;
          _restoreConfirmed = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      PopScope<Object?>(canPop: !_restoreConfirmed, child: _history(context));

  Widget _history(BuildContext context) {
    final l10n = context.l10n;
    final t = context.t;
    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: ReadableWidth(
          child: ListView(
            key: const ValueKey('recipe-history-list'),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              PageHeader(
                title: l10n.recipeHistoryTitle,
                backEnabled: !_restoreConfirmed,
              ),
              const SizedBox(height: 16),
              Text(
                l10n.recipeHistoryExplanation,
                style: AppType.ui(14, color: t.ink2, height: 1.5),
              ),
              const SizedBox(height: 20),
              for (final version in _versions) ...[
                _VersionCard(
                  key: ValueKey('recipe-history-version-${version.revision}'),
                  version: version,
                  restoreEnabled: _restoring == null,
                  checking: _checkingHead && _restoring == version.revision,
                  restoring:
                      _restoreConfirmed && _restoring == version.revision,
                  onRestore: () => _restore(version),
                ),
                const SizedBox(height: 12),
              ],
              // The first page: two version cards in outline.
              if (_loading && _versions.isEmpty)
                Semantics(
                  container: true,
                  label: l10n.recipeHistoryLoading,
                  child: const ExcludeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SkeletonCard(rows: 1),
                        SizedBox(height: 12),
                        SkeletonCard(rows: 1),
                      ],
                    ),
                  ),
                ),
              if (_answered && _versions.isEmpty && _error == null)
                CalmState(
                  key: const ValueKey('recipe-history-empty'),
                  card: true,
                  icon: AppIcons.history,
                  title: l10n.recipeHistoryEmptyTitle,
                  text: l10n.recipeHistoryEmptyBody,
                ),
              if (_error != null) ...[
                if (_versions.isNotEmpty) const SizedBox(height: 4),
                CalmState(
                  key: const ValueKey('recipe-history-error'),
                  card: true,
                  icon: AppIcons.cloudOff,
                  text: directSyncErrorMessage(_error!, l10n),
                  actions: [
                    SoftPillButton(
                      key: const ValueKey('recipe-history-retry'),
                      label: l10n.commonBootUnansweredRetry,
                      icon: AppIcons.refresh,
                      onTap: _load,
                    ),
                  ],
                ),
              ] else if (!_loading && _next != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Center(
                    child: SoftPillButton(
                      key: const ValueKey('recipe-history-load-more'),
                      label: l10n.recipeHistoryLoadMore,
                      icon: AppIcons.expandMore,
                      tone: SoftPillTone.neutral,
                      onTap: _load,
                    ),
                  ),
                ),
              // Earlier versions on their way. A restore shows its progress on
              // the tapped version's pill instead, next to where it started.
              if (_loading && _versions.isNotEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: AppSpinner(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One timeline entry as a card: title and when, tap to read the version's
/// content and restore it.
class _VersionCard extends StatefulWidget {
  const _VersionCard({
    super.key,
    required this.version,
    required this.restoreEnabled,
    required this.onRestore,
    this.checking = false,
    this.restoring = false,
  });

  final RecipeVersion version;

  /// False while any restore is in flight.
  final bool restoreEnabled;

  /// True while THIS version's restore reads the current head, before the
  /// dialog asks: its pill says so.
  final bool checking;

  /// True while THIS version is being restored (after the confirm): its
  /// pill says so.
  final bool restoring;
  final VoidCallback onRestore;

  @override
  State<_VersionCard> createState() => _VersionCardState();
}

class _VersionCardState extends State<_VersionCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final material = MaterialLocalizations.of(context);
    final t = context.t;
    final version = widget.version;
    final recipe = version.recipe;
    final when = version.recordedAt.toLocal();
    final meta = [
      material.formatFullDate(when),
      material.formatTimeOfDay(TimeOfDay.fromDateTime(when)),
      // "Version 4" never parts at its space.
      l10n.recipeHistoryVersion(version.revision).replaceAll(' ', ' '),
      if (version.deleted) l10n.recipeHistoryDeleted,
    ].join(' · ');
    final ingredients = recipe.hasStructuredIngredients
        ? weighedIngredientLines(recipe, l10n)
        : recipe.displayIngredients(l10n).trim();
    final preparation = recipe.displayPreparation(l10n).trim();
    // From 1.5x text the title gets the tile's width.
    final large = MediaQuery.textScalerOf(context).scale(16) > 24;
    final header = Semantics(
      button: true,
      expanded: _expanded,
      child: InkWell(
        onTap: () => setState(() => _expanded = !_expanded),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!large) ...[
                IconBadge(
                  icon: version.deleted ? AppIcons.delete : AppIcons.history,
                  tone: IconBadgeTone.accent,
                  color: version.deleted ? t.danger : null,
                ),
                const SizedBox(width: kRowLeadingGap),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      version.hasRecipeContent
                          ? recipe.displayTitle(l10n)
                          : l10n.recipeHistoryDeletionOnlyTitle,
                      style: AppType.display(16, color: t.ink, height: 1.25),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      meta,
                      style: AppType.ui(13, color: t.ink2, height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AnimatedRotation(
                turns: _expanded ? 0.5 : 0,
                duration: motionDuration(context, kMotionEnter),
                curve: kMotionCurve,
                child: Icon(
                  AppIcons.expandMore,
                  size: AppIconSize.standard,
                  color: t.ink2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final body = Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (version.hasRecipeContent) ...[
            // The version reads like the recipe detail: ingredients as a
            // bullet list, preparation as numbered steps.
            if (ingredients.isNotEmpty) ...[
              _VersionSection(l10n.recipesSectionIngredients),
              RecipeIngredientLines(
                text: ingredients,
                hint: recipe.hasStructuredIngredients
                    ? l10n.recipeIngredientsOriginalBatch(recipe.batchServings)
                    : recipe.hasImportedIngredientContext
                    ? recipe.ingredientQuantityHint(l10n)
                    : '',
              ),
              const SizedBox(height: kSpace16),
            ],
            if (preparation.isNotEmpty) ...[
              _VersionSection(l10n.recipesSectionPreparation),
              RecipePreparationSteps(
                text: preparation,
                empty: l10n.recipesNoDataProvided,
              ),
              const SizedBox(height: kSpace16),
            ],
            SoftPillButton(
              key: ValueKey('recipe-history-restore-${version.revision}'),
              label: widget.restoring
                  ? l10n.recipeHistoryRestoring
                  : widget.checking
                  ? l10n.recipeHistoryChecking
                  : l10n.recipeHistoryRestore,
              icon: AppIcons.restore,
              onTap: widget.restoreEnabled ? widget.onRestore : null,
            ),
          ] else
            Text(
              l10n.recipeHistoryDeletionOnlyDetail,
              style: AppType.ui(14, color: t.ink2, height: 1.5),
            ),
        ],
      ),
    );
    return Material(
      color: t.surf,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(rCard),
        side: BorderSide(color: t.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: maybeAnimatedSize(
        context,
        duration: kMotionEnter,
        curve: kMotionCurve,
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [header, if (_expanded) body],
        ),
      ),
    );
  }
}

/// A quiet label over one part of an opened version ("Zutaten").
class _VersionSection extends StatelessWidget {
  const _VersionSection(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: kSpace8),
    child: Text(label, style: AppType.caption(context.t.ink2)),
  );
}
