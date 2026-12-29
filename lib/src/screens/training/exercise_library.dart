import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../theme/app_tokens.dart';
import '../../training/exercise_catalog.dart';
import '../../widgets/design/design.dart';
import 'exercise_demo.dart'
    show ExerciseIllustration, gearLabel, levelLabel, showExerciseDemo;

Future<void> showExerciseLibrary(BuildContext context) =>
    showEatovaSheet<void>(context, const _ExerciseLibrary());

class _ExerciseLibrary extends StatefulWidget {
  const _ExerciseLibrary();

  @override
  State<_ExerciseLibrary> createState() => _ExerciseLibraryState();
}

class _ExerciseLibraryState extends State<_ExerciseLibrary> {
  final _search = TextEditingController();
  ExerciseGear? _gear;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<ExerciseMove> _matches(AppLocalizations l10n) {
    final query = _search.text.trim().toLowerCase();
    final exact = query.isEmpty ? null : exerciseForName(query);
    bool allowed(ExerciseMove move) => _gear == null || _gear == move.gear;
    return [
      if (exact != null && allowed(exact)) exact,
      for (final move in ExerciseMove.values)
        if (move != exact &&
            allowed(move) &&
            (query.isEmpty ||
                move.name(l10n).toLowerCase().contains(query) ||
                move.area(l10n).toLowerCase().contains(query)))
          move,
    ];
  }

  double? _thumbnailWidth(BuildContext context) {
    if (narrowWithLargeText(context)) return null;
    if (listRowStacked(context)) return 88;
    // Reserve room for "Sprungkniebeuge", both ListRow gaps and the play icon.
    const insets =
        2 * kCardInset + kRowLeadingGap + kSpace12 + AppIconSize.standard;
    final titleWidth = MediaQuery.textScalerOf(context).scale(15) * 8.25;
    final room = MediaQuery.sizeOf(context).width - insets - titleWidth;
    return room.clamp(52.0, 88.0);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = context.t;
    final moves = _matches(l10n);
    final thumbWidth = _thumbnailWidth(context);
    return SafeArea(
      top: false,
      child: CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          PinnedHeaderSliver(
            child: ColoredBox(
              color: t.bg,
              child: SheetHeader(
                title: l10n.exerciseLibraryTitle,
                onClose: () => Navigator.pop(context),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: kPageGutter),
              child: SheetField(
                fieldKey: const ValueKey('exercise-library-search'),
                controller: _search,
                shape: SheetFieldShape.pill,
                hint:
                    MediaQuery.textScalerOf(context).scale(14) > 17 ||
                        MediaQuery.sizeOf(context).width < 360
                    ? l10n.foodSearchButtonTooltip
                    : l10n.exerciseLibrarySearch,
                semanticLabel: l10n.exerciseLibrarySearch,
                prefix: Icon(AppIcons.search, color: t.ink2),
                suffix: _search.text.isEmpty
                    ? null
                    : AppIconButton(
                        icon: AppIcons.close,
                        tone: IconButtonTone.plain,
                        size: IconButtonSize.compact,
                        semanticLabel: l10n.foodSearchClear,
                        onTap: () => setState(_search.clear),
                      ),
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => FocusScope.of(context).unfocus(),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                kPageGutter,
                0,
                kPageGutter,
                kSpace8,
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: kSpace8,
                  children: [
                    for (final gear in const [null, ...ExerciseGear.values])
                      FilterChipPill(
                        label: gear == null
                            ? l10n.exerciseLibraryAll
                            : gearLabel(l10n, gear),
                        size: FilterChipSize.sm,
                        selected: gear == _gear,
                        onTap: () => setState(() => _gear = gear),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (moves.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(kSpace20),
                child: SignalNote(
                  l10n.exerciseLibraryNoMatches,
                  icon: AppIcons.searchOff,
                  liveRegion: true,
                ),
              ),
            )
          else
            SliverList.separated(
              itemCount: moves.length,
              itemBuilder: (_, index) =>
                  _ExerciseRow(move: moves[index], thumbWidth: thumbWidth),
              separatorBuilder: (_, _) => Divider(
                height: 1,
                color: t.line,
                indent: thumbWidth != null && !listRowStacked(context)
                    ? kCardInset + thumbWidth + kRowLeadingGap
                    : kCardInset,
                endIndent: kCardInset,
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: kSpace16)),
        ],
      ),
    );
  }
}

class _ExerciseRow extends StatelessWidget {
  const _ExerciseRow({required this.move, required this.thumbWidth});

  final ExerciseMove move;
  final double? thumbWidth;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListRow(
      dense: thumbWidth != null,
      title: move.name(l10n),
      subtitle: '${move.area(l10n)} · ${levelLabel(l10n, move.level)}',
      leading: thumbWidth == null
          ? null
          : SizedBox(
              width: thumbWidth,
              height: 76,
              child: ExerciseIllustration(move: move),
            ),
      end: Icon(
        AppIcons.playArrow,
        semanticLabel: l10n.trainingExerciseDemo,
        size: AppIconSize.standard,
        color: context.t.accentText,
      ),
      onTap: () {
        FocusScope.of(context).unfocus();
        showExerciseDemo(context, move);
      },
    );
  }
}
