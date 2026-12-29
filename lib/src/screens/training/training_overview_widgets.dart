import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../l10n/l10n.dart';
import '../../models/training_history.dart';
import '../../models/training_insights.dart';
import '../../models/training_log.dart';
import '../../models/training_session.dart';
import '../../theme/app_tokens.dart';
import '../../training/exercise_catalog.dart';
import '../../widgets/common/lively.dart';
import '../../widgets/common/motion.dart';
import '../../widgets/design/design.dart';
import 'exercise_demo.dart';
import 'training_actual_fields.dart' show formatTrainingWeight;
import 'training_studio_widgets.dart';

// In-tab building blocks of the redesigned Training root (dark redesign
// 2026-09-28). They only render values the store derived
// (`models/training_insights.dart`); none of them computes a training rule.

/// Figtree's natural line height, the design's CSS `normal` (the theme's
/// default since the final wave; kept explicit for the measured rows).
const double kTrainingLine = AppType.normalHeight;

/// Text scaler for the 30 px card headings: they are large text already and
/// grow to 42 px, so a long single word ("Oberkörper") still fits the card
/// on a 320 px phone instead of breaking mid-word.
TextScaler trainingHeadingScaler(BuildContext context) =>
    MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4);

/// From 150 % text on, rows that share their width with a trailing control
/// stack it instead, or their words break mid-way ("workou|t").
bool trainingLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(16) > 24;

/// The workout card's surface: a hero card with an accent hairline and a
/// violet glow in its top right corner. A [Material], so rows ripple on it.
class TrainingHeroCard extends StatelessWidget {
  const TrainingHeroCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Material(
      color: t.surf,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(rHero),
        side: BorderSide(color: t.accent.withValues(alpha: 0.18)),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -90,
            top: -120,
            width: 300,
            height: 300,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: [
                      t.arcStart.withValues(alpha: 0.3),
                      t.arcStart.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
            child: child,
          ),
        ],
      ),
    );
  }
}

/// "This week": the finished workouts per local day (Monday to Sunday), the
/// today highlight and the done count, "2 of 4" with the selected plan's
/// optional weekly [target]. Plans carry no weekday schedule, so a day never
/// claims a planned type or a rest day.
class TrainingWeekCard extends StatelessWidget {
  const TrainingWeekCard({super.key, required this.week, this.target});

  final TrainingWeek week;

  /// The plan's planned sessions per week; null shows the count alone.
  final int? target;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    final dates = DateFormat.MMMd(l10n.localeName);
    final range = '${dates.format(week.start)} – ${dates.format(week.end)}';
    final count = '${week.doneSessions}';
    return AppCard(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 12,
              runSpacing: 2,
              children: [
                HeadingSemantics(
                  level: 2,
                  child: Text(
                    l10n.trainingWeekTitle,
                    style: AppType.ui(
                      15,
                      weight: FontWeight.w700,
                      color: t.ink,
                      height: kTrainingLine,
                    ),
                  ),
                ),
                // "1 of 4" reads as one figure in ink; "done" and the range
                // stay muted.
                Text.rich(
                  key: const ValueKey('training-week-summary'),
                  TextSpan(
                    children: [
                      TextSpan(
                        text: count,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: t.ink,
                        ),
                      ),
                      if (target case final target?)
                        TextSpan(
                          text: ' ${l10n.trainingWeekOfTarget(target)}',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: t.ink,
                          ),
                        ),
                      TextSpan(text: ' ${l10n.trainingWeekDone} · $range'),
                    ],
                  ),
                  style: AppType.ui(
                    13,
                    color: t.ink2,
                    height: kTrainingLine,
                    tabular: true,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < week.days.length; i++) ...[
                if (i > 0) const SizedBox(width: 2),
                Expanded(child: _WeekDayCell(day: week.days[i])),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _WeekDayCell extends StatelessWidget {
  const _WeekDayCell({required this.day});

  final TrainingWeekDay day;

  /// Today's column: a tall, narrow cell, rounder than [rControl] and below
  /// the [rThumb] of square tiles.
  static const double _todayRadius = 16;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    final locale = l10n.localeName;
    // Two letters like the design ("Mo", "Tu"; German "Mo." without dot).
    final short = DateFormat(null, locale)
        .dateSymbols
        .SHORTWEEKDAYS[day.date.weekday % 7]
        .replaceAll('.', '')
        .characters
        .take(2)
        .toString();
    final today = day.isToday;
    final label = [
      DateFormat.MMMMEEEEd(locale).format(day.date),
      if (today) l10n.trainingWeekDayToday,
      day.done ? l10n.trainingWeekDayDone : l10n.trainingWeekDayOpen,
    ].join(', ');
    final marker = day.done
        ? DecoratedBox(
            key: ValueKey('training-week-done-${day.date.weekday}'),
            decoration: BoxDecoration(
              color: t.accentFill,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: t.accentGlow.withValues(alpha: 0.45),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: SizedBox.square(
              dimension: 34,
              child: Center(
                child: AppIcon(
                  AppSymbol.training,
                  size: 18,
                  color: t.onAccentFill,
                ),
              ),
            ),
          )
        : DecoratedBox(
            decoration: BoxDecoration(
              color: t.surfRaised,
              shape: BoxShape.circle,
            ),
            child: SizedBox.square(
              dimension: 34,
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: today ? t.accentText : t.inkFaint,
                    shape: BoxShape.circle,
                  ),
                  child: const SizedBox.square(dimension: 6),
                ),
              ),
            ),
          );
    return Semantics(
      key: ValueKey('training-week-day-${day.date.weekday}'),
      container: true,
      selected: today,
      label: label,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: today
            ? BoxDecoration(
                color: t.accent.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(_todayRadius),
              )
            : null,
        child: Column(
          children: [
            // A seventh of a 320 px card: at large text "We" wrapped and
            // its second letter was clipped away; it shrinks to fit instead.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                short,
                maxLines: 1,
                style: AppType.ui(
                  12,
                  weight: today ? FontWeight.w700 : FontWeight.w600,
                  color: today ? t.accentText : t.ink3,
                  height: kTrainingLine,
                ),
              ),
            ),
            const SizedBox(height: 6),
            marker,
            const SizedBox(height: 6),
            Text(
              '${day.date.day}',
              maxLines: 1,
              style: AppType.ui(
                11,
                weight: today ? FontWeight.w800 : FontWeight.w600,
                color: today
                    ? t.accentText
                    : day.done
                    ? t.inkMuted
                    : t.ink3,
                height: kTrainingLine,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One meta item of the workout card ("6 exercises", "≈ 50 min").
class TrainingMetaItem extends StatelessWidget {
  const TrainingMetaItem({
    super.key,
    required this.icon,
    required this.text,
    this.semanticLabel,
  });

  final IconData icon;
  final String text;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: AppIconSize.small, color: t.ink2),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            semanticsLabel: semanticLabel,
            style: AppType.ui(
              13,
              weight: FontWeight.w600,
              color: t.ink2,
              height: kTrainingLine,
            ),
          ),
        ),
      ],
    );
  }
}

/// The selected workout owns the preview, including a hand-picked workout
/// or the frozen plan behind Resume. Only the shared stills are loaded here.
class TrainingWorkoutBrief extends StatelessWidget {
  const TrainingWorkoutBrief({
    super.key,
    required this.eyebrow,
    required this.shown,
    required this.session,
  });

  final String eyebrow;
  final TrainingNextWorkout shown;
  final TrainingSessionSnapshot? session;

  ExerciseMove? get _pose {
    final saved = session;
    if (saved != null) {
      if (saved.phase == TrainingSessionPhase.review) return null;
      // Rest belongs to the set just finished. At an exercise boundary
      // the player resumes on the following movement.
      final advance =
          saved.phase == TrainingSessionPhase.rest &&
          saved.setIndex + 1 == saved.exercise.sets;
      final index = saved.exerciseIndex + (advance ? 1 : 0);
      if (index >= saved.workout.exercises.length) return null;
      return exerciseForName(saved.workout.exercises[index].name);
    }

    final exercises = shown.workout.exercises;
    final first = exercises.first;
    final opening = exerciseForName(first.name);
    // The sample plans all open with the same five-minute march. Show a
    // working movement on the cover while retaining the prescribed order.
    final warmup =
        opening == ExerciseMove.marchInPlace &&
        first.sets == 1 &&
        first.durationSeconds == 300;
    if (opening != null && !warmup) return opening;
    for (final exercise in exercises.skip(1)) {
      final move = exerciseForName(exercise.name);
      if (move != null) return move;
    }
    return opening;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    final saved = session;
    final move = _pose;
    final titleStyle = AppType.display(30, color: t.ink, height: 1.05);
    final scaler = trainingHeadingScaler(context);
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          eyebrow.toUpperCase(),
          key: const ValueKey('training-card-eyebrow'),
          semanticsLabel: eyebrow,
          style: AppType.ui(
            12,
            weight: FontWeight.w800,
            color: t.accentText,
            letterSpacing: 0.96,
            height: kTrainingLine,
          ),
        ),
        const SizedBox(height: kSpace8),
        HeadingSemantics(
          level: 2,
          child: Text(
            shown.title,
            key: const ValueKey('training-card-title'),
            textScaler: scaler,
            style: titleStyle,
          ),
        ),
      ],
    );
    final facts = [
      TrainingMetaItem(
        icon: AppIcons.sort,
        text: l10n.trainingPageExerciseCount(shown.exerciseCount),
      ),
      TrainingMetaItem(
        icon: AppIcons.fitnessCenter,
        text: saved == null
            ? l10n.trainingPlannedSetCount(shown.workout.totalSets)
            : l10n.trainingTimerSetsDone(
                saved.completedSets.length,
                saved.totalSets,
              ),
        semanticLabel: saved == null
            ? null
            : l10n.trainingTimerProgress(
                saved.completedSets.length,
                saved.totalSets,
              ),
      ),
      TrainingMetaItem(
        icon: AppIcons.schedule,
        text: l10n.trainingMinutesEstimate(shown.estimatedMinutes),
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final size = (box.maxWidth * 0.44).clamp(104.0, 172.0);
        final available = box.maxWidth - size - kSpace12;
        final art = move == null
            ? null
            : SizedBox.square(
                key: const ValueKey('training-workout-pose'),
                dimension: size,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      radius: 0.6,
                      colors: [
                        t.orbBody.withValues(alpha: 0.28),
                        t.orbBody.withValues(alpha: 0),
                      ],
                    ),
                  ),
                  child: ExerciseIllustration(move: move),
                ),
              );
        if (art == null ||
            available < MediaQuery.textScalerOf(context).scale(13) * 8) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: kSpace12,
            children: [
              heading,
              if (art != null) Center(child: art),
              Wrap(spacing: kSpace12, runSpacing: kSpace8, children: facts),
            ],
          );
        }

        // Give a long title the full card width before splitting a word
        // beside the illustration, especially in German.
        final measure = TextPainter(
          text: TextSpan(text: shown.title, style: titleStyle),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 2,
        )..layout(maxWidth: available);
        final above =
            measure.didExceedMaxLines || measure.minIntrinsicWidth > available;
        measure.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: kSpace8,
          children: [
            if (above) heading,
            Row(
              spacing: kSpace12,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: kSpace8,
                    children: [if (!above) heading, ...facts],
                  ),
                ),
                art,
              ],
            ),
          ],
        );
      },
    );
  }
}

/// "Last time 75 kg × 8" for the best set of the last session, or null
/// (never trained, or a timed set without repetitions).
String? trainingLastTimeText(AppLocalizations l10n, TrainingSetActual? set) {
  final reps = set?.reps;
  if (set == null || reps == null) return null;
  final weight = set.weightKg;
  return weight == null || weight <= 0
      ? l10n.trainingLastTimeReps(reps)
      : l10n.trainingLastTimeWeight(formatTrainingWeight(weight, l10n), reps);
}

/// Exercise thumbnails open the demo. Names and prescriptions open the
/// prescribed rest and notes independently, including for custom exercises.
class TrainingExerciseRows extends StatefulWidget {
  const TrainingExerciseRows({super.key, required this.exercises});

  final List<TrainingExercisePreview> exercises;

  @override
  State<TrainingExerciseRows> createState() => _TrainingExerciseRowsState();
}

class _TrainingExerciseRowsState extends State<TrainingExerciseRows> {
  final Set<int> _expanded = {};
  bool _all = false;

  @override
  void didUpdateWidget(covariant TrainingExerciseRows oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Rebuilding a preview from history leaves notes open. A different
    // selection resets them even when its exercises have no saved IDs.
    final before = oldWidget.exercises;
    final after = widget.exercises;
    if (before.length != after.length ||
        after.indexed.any((item) {
          final old = before[item.$1].exercise;
          final next = item.$2.exercise;
          return old.id != next.id || old.name != next.name;
        })) {
      _expanded.clear();
      _all = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    final exercises = widget.exercises;
    final visible = _all ? exercises.length : math.min(3, exercises.length);
    final reveal = _all
        ? l10n.trainingStudioLessExercises
        : l10n.trainingStudioAllExercises(exercises.length);
    final divider = Divider(height: 1, color: t.cardBorder);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < visible; i++) ...[divider, _row(context, i)],
        if (exercises.length > 3) ...[
          divider,
          Semantics(
            button: true,
            expanded: _all,
            label: reveal,
            child: InkWell(
              key: const ValueKey('training-all-exercises'),
              onTap: () => setState(() => _all = !_all),
              child: ExcludeSemantics(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: kButtonMinHeight,
                  ),
                  child: Row(
                    spacing: kSpace8,
                    children: [
                      Expanded(
                        child: Text(
                          _all
                              ? reveal
                              : l10n.trainingMoreExercises(
                                  exercises
                                      .skip(3)
                                      .map((preview) => preview.exercise.name)
                                      .join(', '),
                                ),
                          maxLines: _all ? null : 2,
                          overflow: _all ? null : TextOverflow.ellipsis,
                          style: AppType.ui(
                            14,
                            weight: FontWeight.w700,
                            color: t.accentText,
                          ),
                        ),
                      ),
                      Icon(
                        _all ? AppIcons.expandLess : AppIcons.expandMore,
                        color: t.accentText,
                        size: AppIconSize.standard,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _row(BuildContext context, int i) {
    final t = context.t;
    final l10n = context.l10n;
    final preview = widget.exercises[i];
    final exercise = preview.exercise;
    final seconds = exercise.durationSeconds;
    final prescription = seconds == null
        ? l10n.trainingPageSetsReps(exercise.sets, exercise.reps!)
        : seconds % 60 == 0
        ? l10n.coachWorkoutLogSetsMinutes(exercise.sets, seconds ~/ 60)
        : l10n.trainingPageSetsTime(exercise.sets, seconds);
    final last = trainingLastTimeText(l10n, preview.lastTopSet);
    final expanded = _expanded.contains(i);
    final move = exerciseForName(exercise.name);
    final large = trainingLargeText(context);
    final leading = move == null
        ? TrainingIndexBadge(number: i + 1)
        : TrainingDemoButton(
            key: ValueKey('training-exercise-demo-$i'),
            thumbnail: ExerciseIllustration(move: move),
            exercise: exercise.name,
            onTap: () => showExerciseDemo(context, move),
          );
    Widget withLeading(Widget body) => large
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: kSpace8,
            children: [leading, body],
          )
        : Row(
            spacing: kSpace12,
            children: [
              leading,
              Expanded(child: body),
            ],
          );

    final details = Row(
      spacing: kSpace8,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: kSpace4,
            children: [
              Text(
                exercise.name,
                style: AppType.ui(
                  15,
                  weight: FontWeight.w700,
                  color: t.ink,
                  height: kTrainingLine,
                ),
              ),
              Wrap(
                spacing: kSpace12,
                runSpacing: kSpace4,
                children: [
                  Text(
                    last != null && exercise.reps != null
                        ? l10n.trainingSetsRepsShort(
                            exercise.sets,
                            exercise.reps!,
                          )
                        : prescription,
                    style: AppType.ui(
                      13,
                      weight: FontWeight.w600,
                      color: t.ink2,
                      tabular: true,
                    ),
                  ),
                  if (last != null)
                    Text(last, style: AppType.ui(13, color: t.ink3)),
                ],
              ),
            ],
          ),
        ),
        Icon(
          expanded ? AppIcons.expandLess : AppIcons.expandMore,
          size: AppIconSize.standard,
          color: t.ink2,
        ),
      ],
    );
    final summary = Semantics(
      button: true,
      expanded: expanded,
      label: ['${i + 1}. ${exercise.name}', prescription, ?last].join(', '),
      child: InkWell(
        key: ValueKey('training-exercise-$i'),
        onTap: () => setState(() {
          expanded ? _expanded.remove(i) : _expanded.add(i);
        }),
        child: ExcludeSemantics(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kButtonMinHeight),
            child: move == null ? withLeading(details) : details,
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: kSpace8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (move == null) summary else withLeading(summary),
          maybeAnimatedSize(
            context,
            duration: const Duration(milliseconds: 180),
            alignment: Alignment.topCenter,
            child: expanded
                ? Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: large ? 0 : IconButtonSize.large.target + kSpace12,
                      top: kSpace8,
                      bottom: kSpace4,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: kSpace4,
                      children: [
                        Text(
                          l10n.trainingPageRestSeconds(exercise.restSeconds),
                          style: AppType.ui(
                            13,
                            weight: FontWeight.w600,
                            color: t.accentText,
                          ),
                        ),
                        if (exercise.notes.isNotEmpty)
                          Text(
                            exercise.notes,
                            style: AppType.ui(13, color: t.ink2, height: 1.45),
                          ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

/// The round secondary action next to "Start workout": the app's large
/// neutral [AppIconButton] under its older name.
class TrainingRoundButton extends StatelessWidget {
  const TrainingRoundButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback? onTap;

  /// Shows a spinner instead of the glyph (e.g. while a plan is deleted).
  final bool busy;

  @override
  Widget build(BuildContext context) => AppIconButton(
    icon: icon,
    semanticLabel: semanticLabel,
    size: IconButtonSize.large,
    busy: busy,
    onTap: onTap,
  );
}

/// One tile of the "Quick start" grid: icon tile plus label, 64 px high.
class TrainingQuickTile extends StatelessWidget {
  const TrainingQuickTile({
    super.key,
    required this.icon,
    required this.label,
    required this.tint,
    required this.ink,
    required this.onTap,
    this.semanticLabel,
  });

  /// An [Icon] or [AppIcon]; it inherits size and color.
  final Widget icon;
  final String label;
  final Color tint;
  final Color ink;
  final VoidCallback onTap;

  /// Spoken instead of the short visible [label], when that needs context.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Semantics(
      container: true,
      button: true,
      label: semanticLabel ?? label,
      child: PressScale(
        child: Material(
          color: t.surf,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(rTile),
            side: BorderSide(color: t.cardBorder),
          ),
          child: InkWell(
            onTap: onTap,
            child: ExcludeSemantics(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 64),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: tint,
                          borderRadius: BorderRadius.circular(rChip),
                        ),
                        child: IconTheme(
                          data: IconThemeData(size: 20, color: ink),
                          child: Center(child: icon),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          label,
                          style: AppType.ui(
                            14,
                            weight: FontWeight.w700,
                            color: t.ink,
                            height: kTrainingLine,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lays [tiles] out two per row like the design, one per row when a label
/// would have to break inside a word (narrow phones, large text). An odd last
/// tile takes the whole row.
class TrainingQuickGrid extends StatelessWidget {
  const TrainingQuickGrid({super.key, required this.tiles});

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final font = MediaQuery.textScalerOf(context).scale(14);
        // Tile padding 2 × 12, icon tile 38, gap 10.
        final labelWidth = (constraints.maxWidth - 10) / 2 - 72;
        final columns = labelWidth >= font * 4.5 ? 2 : 1;
        final rows = <Widget>[];
        for (var i = 0; i < tiles.length; i += columns) {
          if (rows.isNotEmpty) rows.add(const SizedBox(height: 10));
          final pair = columns == 2 && i + 1 < tiles.length;
          rows.add(
            pair
                ? IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: tiles[i]),
                        const SizedBox(width: 10),
                        Expanded(child: tiles[i + 1]),
                      ],
                    ),
                  )
                : tiles[i],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }
}

/// Training volume in kg, exact: grouped ("1,980"), with up to two decimals
/// only when the total has any (weights carry two). Tonnes with one decimal
/// hid up to 50 kg: 1,980 kg read "2.0".
NumberFormat _volumeFormat(double kg, String locale) =>
    NumberFormat((kg * 100).round() % 100 == 0 ? '#,##0' : '#,##0.##', locale);

/// "Weekly volume": bars for five full weeks plus the current one, with the
/// kilograms of the selected week and its change against the week before.
/// The running week is selected until a bar is tapped.
class TrainingVolumeCard extends StatefulWidget {
  const TrainingVolumeCard({super.key, required this.trend});

  final TrainingVolumeTrend trend;

  @override
  State<TrainingVolumeCard> createState() => _TrainingVolumeCardState();
}

class _TrainingVolumeCardState extends State<TrainingVolumeCard> {
  /// Start of the tapped week. Null, or a week that left the chart, selects
  /// the running week; a date (not an index) survives the week rollover.
  DateTime? _picked;

  void _select(TrainingVolumeWeek week) {
    final picked = week.isCurrent ? null : week.start;
    if (picked == _picked) return;
    HapticFeedback.selectionClick();
    setState(() => _picked = picked);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    final locale = l10n.localeName;
    String kg(double value) => _volumeFormat(value, locale).format(value);
    final weeks = widget.trend.weeks;
    final highest = weeks.fold<double>(
      0,
      (max, week) => math.max(max, week.volumeKg),
    );
    final title = HeadingSemantics(
      level: 2,
      child: Text(
        l10n.trainingVolumeTitle,
        style: AppType.ui(
          13,
          weight: FontWeight.w700,
          color: t.ink2,
          height: kTrainingLine,
        ),
      ),
    );
    if (highest <= 0) {
      return AppCard(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            title,
            const SizedBox(height: 6),
            Text(
              l10n.trainingVolumeEmpty,
              key: const ValueKey('training-volume-empty'),
              style: AppType.ui(14, color: t.ink2, height: 1.45),
            ),
          ],
        ),
      );
    }
    final dates = DateFormat.MMMd(locale);
    final picked = weeks.indexWhere((week) => week.start == _picked);
    final highlight = picked < 0 ? weeks.length - 1 : picked;
    final selected = weeks[highlight];
    final caption = selected.isCurrent
        ? l10n.trainingVolumeThisWeek
        : highlight == weeks.length - 2
        ? l10n.trainingVolumeLastWeek
        : l10n.trainingVolumeWeekOf(dates.format(selected.start));
    final change = widget.trend.changePercentAt(highlight);
    // The running week is partial: it reports its share of last week instead
    // of a drop that only means the week is not over.
    final changeText = change == null
        ? null
        : selected.isCurrent
        ? (selected.volumeKg > 0
              ? l10n.trainingVolumeShareOfLastWeek((change + 100).round())
              : null)
        : switch (change.round()) {
            > 0 && final up => l10n.trainingVolumeUp(up),
            < 0 && final down => l10n.trainingVolumeDown(-down),
            _ => l10n.trainingVolumeSame,
          };
    final spoken = [
      for (final week in weeks)
        week.isCurrent
            ? l10n.trainingVolumeCurrentSemantics(kg(week.volumeKg))
            : l10n.trainingVolumeWeekSemantics(
                dates.format(week.start),
                kg(week.volumeKg),
              ),
    ];
    // The value label sits in the 124 px chart: it grows with the text scale
    // up to 1.3x and shrinks to fit its column rather than being cut off.
    final chartScaler = MediaQuery.textScalerOf(
      context,
    ).clamp(maxScaleFactor: 1.3);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          const SizedBox(height: 2),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 4,
            children: [
              CountingText(
                value: selected.volumeKg,
                format: _volumeFormat(selected.volumeKg, locale).format,
                textKey: const ValueKey('training-volume-value'),
                style: AppType.display(
                  30,
                  color: t.ink,
                  letterSpacing: -0.6,
                  height: 1.1,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  caption,
                  key: const ValueKey('training-volume-caption'),
                  style: AppType.ui(
                    15,
                    weight: FontWeight.w600,
                    color: t.ink2,
                    height: kTrainingLine,
                  ),
                ),
              ),
            ],
          ),
          if (changeText != null) ...[
            const SizedBox(height: 2),
            Text(
              changeText,
              key: const ValueKey('training-volume-change'),
              style: AppType.ui(13, color: t.ink3, height: kTrainingLine),
            ),
          ],
          const SizedBox(height: 16),
          Stack(
            children: [
              ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      height: 124,
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: t.lineStrong)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (var i = 0; i < weeks.length; i++) ...[
                            if (i > 0) const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  if (i == highlight) ...[
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        kg(weeks[i].volumeKg),
                                        key: const ValueKey(
                                          'training-volume-bar-label',
                                        ),
                                        maxLines: 1,
                                        softWrap: false,
                                        textScaler: chartScaler,
                                        style: AppType.ui(
                                          12,
                                          weight: FontWeight.w800,
                                          color: t.ink,
                                          height: kTrainingLine,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                  ],
                                  // Grows in on first display and moves to
                                  // a new height when a workout lands.
                                  TweenAnimationBuilder<double>(
                                    tween: Tween<double>(
                                      begin: 0,
                                      end: math.max(
                                        4,
                                        96 * weeks[i].volumeKg / highest,
                                      ),
                                    ),
                                    duration: motionDuration(
                                      context,
                                      kMotionValue,
                                    ),
                                    curve: kMotionCurve,
                                    builder: (context, height, _) => Container(
                                      key: ValueKey('training-volume-bar-$i'),
                                      height: height,
                                      decoration: BoxDecoration(
                                        color: i == highlight
                                            ? t.accentFill
                                            : t.chartViolet,
                                        borderRadius:
                                            const BorderRadius.vertical(
                                              top: Radius.circular(4),
                                            ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < weeks.length; i++) ...[
                          if (i > 0) const SizedBox(width: 10),
                          Expanded(
                            child: _VolumeAxisLabel(
                              weeks[i].isCurrent
                                  ? l10n.trainingVolumeNow
                                  : dates.format(weeks[i].start),
                              textScaler: chartScaler,
                              style: AppType.ui(
                                11,
                                weight: i == highlight
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: i == highlight ? t.inkMuted : t.ink3,
                                height: kTrainingLine,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              // One target per week over its bar, its label and half of each
              // gap, so a target is wider than the bar itself.
              Positioned.fill(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < weeks.length; i++)
                      Expanded(
                        child: Semantics(
                          key: ValueKey('training-volume-week-$i'),
                          container: true,
                          button: true,
                          selected: i == highlight,
                          label: spoken[i],
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _select(weeks[i]),
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Recent": the newest workouts with date, duration and PR badge; a row
/// opens that workout, "All workouts" the history.
/// A week's label under its bar: up to two lines, wrapping between words.
/// Grows with the text like the value label (up to 1.3x); when a single word
/// is still wider than the column, one word per line, scaled to fit, rather
/// than splitting "Au|g" or "No|w".
class _VolumeAxisLabel extends StatelessWidget {
  const _VolumeAxisLabel(
    this.text, {
    required this.style,
    required this.textScaler,
  });

  final String text;
  final TextStyle style;
  final TextScaler textScaler;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final words = text.split(' ');
        final painter = TextPainter(
          textDirection: Directionality.of(context),
          textScaler: textScaler,
        );
        var widest = 0.0;
        for (final word in words) {
          painter
            ..text = TextSpan(text: word, style: style)
            ..layout();
          widest = math.max(widest, painter.width);
        }
        painter.dispose();
        if (widest <= constraints.maxWidth) {
          return Text(
            text,
            textAlign: TextAlign.center,
            maxLines: 2,
            textScaler: textScaler,
            style: style,
          );
        }
        return FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            words.join('\n'),
            textAlign: TextAlign.center,
            textScaler: textScaler,
            style: style,
          ),
        );
      },
    );
  }
}

class TrainingRecentSection extends StatelessWidget {
  const TrainingRecentSection({
    super.key,
    required this.workouts,
    this.onOpen,
    this.onOpenAll,
  });

  final List<TrainingWorkoutSummary> workouts;
  final ValueChanged<TrainingHistoryEntry>? onOpen;
  final VoidCallback? onOpenAll;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    final open = onOpen;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Spread like a row; when title and link no longer fit side by side
        // (large text) the link wraps under the title instead of halving
        // both into "Recen|t".
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: HeadingSemantics(
                level: 2,
                child: Text(
                  l10n.trainingRecentTitle,
                  style: AppType.display(
                    20,
                    weight: FontWeight.w700,
                    color: t.ink,
                    letterSpacing: -0.2,
                    height: kTrainingLine,
                  ),
                ),
              ),
            ),
            if (onOpenAll != null)
              EatovaTextAction(
                buttonKey: const ValueKey('training-recent-all'),
                onTap: onOpenAll,
                label: l10n.trainingRecentAll,
                textStyle: AppType.ui(
                  14,
                  weight: FontWeight.w700,
                  height: kTrainingLine,
                ),
              ),
          ],
        ),
        const SizedBox(height: 2),
        // The app's grouped list: hairlines start at the text column.
        ListSection(
          inset: ListDividerInset.textLg,
          spacing: 0,
          children: [
            for (final summary in workouts)
              TrainingWorkoutRow(
                key: ValueKey('training-recent-${summary.entry.id}'),
                entry: summary.entry,
                title: summary.title,
                records: summary.personalRecords,
                recordKey: ValueKey('training-recent-pr-${summary.entry.id}'),
                onTap: open == null ? null : () => open(summary.entry),
              ),
          ],
        ),
      ],
    );
  }
}

/// A finished workout as a [ListRow]: the workout's glyph tile, its title,
/// the day with the duration (and an optional [detail] line), the record
/// pill and the chevron to its page. The Recent card and the history share
/// it. One spoken node, "title, day · duration, 2 PRs".
class TrainingWorkoutRow extends StatelessWidget {
  const TrainingWorkoutRow({
    super.key,
    required this.entry,
    required this.title,
    required this.records,
    required this.recordKey,
    this.detail,
    this.onTap,
  });

  final TrainingHistoryEntry entry;
  final String title;
  final int records;
  final Key recordKey;

  /// A second muted line, e.g. "1 of 4 sets completed".
  final String? detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final meta = trainingWorkoutMeta(l10n, entry);
    final badge = records > 0 ? l10n.trainingRecentPrs(records) : null;
    final pill = badge == null
        ? null
        : TrainingRecordBadge(key: recordKey, count: records);
    // From 1.5x text the pill leaves the row's end (and the stacked glyph
    // line, which cannot shrink it) and sits under the text instead.
    final stacked = trainingLargeText(context);
    return Semantics(
      container: true,
      button: onTap != null,
      label: [title, meta, ?detail, ?badge].join(', '),
      onTap: onTap,
      excludeSemantics: true,
      child: ListRow(
        leading: TrainingWorkoutGlyph(workoutIndex: entry.snapshot.workoutIndex),
        title: title,
        subtitle: [meta, ?detail].join('\n'),
        end: stacked ? null : pill,
        below: stacked && pill != null
            ? Padding(
                // Under the title: past the glyph until the row stacks.
                padding: EdgeInsetsDirectional.only(
                  start: listRowStacked(context) ? 0 : 44 + kRowLeadingGap,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: pill,
                ),
              )
            : null,
        trailing: ListTrailing.chevron,
        onTap: onTap,
      ),
    );
  }
}

/// "Fri, Sep 25 · 52 min" for a finished workout: the day, with its year only
/// outside the current one, then the duration, or "Logged" for a free log
/// without one. The Recent rows and the history share it.
String trainingWorkoutMeta(AppLocalizations l10n, TrainingHistoryEntry entry) {
  final finished = entry.finishedAt.toLocal();
  final format = finished.year == clock.now().year
      ? DateFormat.MMMEd(l10n.localeName)
      : DateFormat.yMMMEd(l10n.localeName);
  final day = format.format(finished);
  // No duration, nothing to show ("0 min" would lie). Only a free log says
  // Logged: a played workout can end without a duration too.
  if (trainingEntryHasDuration(entry)) {
    return '$day · ${trainingWorkoutDuration(l10n, entry)}';
  }
  return isLoggedTrainingEntry(entry)
      ? '$day · ${l10n.trainingHistoryLogged}'
      : day;
}

/// Short sessions have a duration too, even when it rounds to zero minutes.
String trainingWorkoutDuration(AppLocalizations l, TrainingHistoryEntry entry) {
  final elapsed = entry.finishedAt.difference(entry.snapshot.startedAt);
  if (elapsed.inSeconds == 0) return '< ${l.trainingHistorySetSeconds(1)}';
  if (elapsed.inMinutes == 0) {
    return l.trainingHistorySetSeconds(elapsed.inSeconds);
  }
  return l.trainingDurationMinutes((elapsed.inSeconds / 60).round());
}

/// The training glyph on a finished workout's tile, in a stable hue per
/// workout of its plan; the hue encodes no workout type.
class TrainingWorkoutGlyph extends StatelessWidget {
  const TrainingWorkoutGlyph({super.key, required this.workoutIndex});

  final int workoutIndex;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final (tint, ink) = switch (workoutIndex % 3) {
      0 => (t.accentTintStrong, t.accentText),
      1 => (t.carbsSurface, t.carbsInk),
      _ => (t.proteinSurface, t.proteinInk),
    };
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(rControl),
      ),
      child: Center(child: AppIcon(AppSymbol.training, size: 22, color: ink)),
    );
  }
}

/// A repetition set as the history shows it: "8 × 25 kg", or "12 reps"
/// without weight.
String trainingSetSummary(AppLocalizations l10n, TrainingSetActual set) {
  final reps = set.reps ?? 0;
  final weight = set.weightKg;
  return weight == null || weight <= 0
      ? l10n.trainingHistoryRepsValue(reps)
      : l10n.trainingHistorySetRepsWeight(
          reps,
          formatTrainingWeight(weight, l10n),
        );
}

/// The records a workout set, named: a trophy heading on the fat hue, then
/// "Bench press · 5 × 80 kg" per exercise ([TrainingRecord]).
class TrainingRecordList extends StatelessWidget {
  const TrainingRecordList({super.key, required this.records});

  final List<TrainingRecord> records;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: t.fatSurface,
        borderRadius: BorderRadius.circular(rControl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.trophy, size: AppIconSize.small, color: t.fatInk),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.trainingRecordsNew(records.length),
                  style: AppType.ui(
                    14,
                    weight: FontWeight.w800,
                    color: t.fatInk,
                    height: kTrainingLine,
                  ),
                ),
              ),
            ],
          ),
          for (final record in records) ...[
            const SizedBox(height: 4),
            Text(
              '${record.exerciseName} · '
              '${trainingSetSummary(l10n, record.set)}',
              style: AppType.ui(14, color: t.ink, height: kTrainingLine),
            ),
          ],
        ],
      ),
    );
  }
}

/// "2 PRs": the personal records a workout set, as the app's [StatusPill]
/// with the trophy on the fat hue.
class TrainingRecordBadge extends StatelessWidget {
  const TrainingRecordBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    // The cap keeps a trailing badge from taking the row; from 1.5x text
    // the rows put it under the text, where the cap only split
    // "2 Rekor|de".
    constraints: BoxConstraints(
      maxWidth: trainingLargeText(context) ? double.infinity : 120,
    ),
    child: StatusPill(
      label: context.l10n.trainingRecentPrs(count),
      icon: AppIcons.trophy,
      color: context.t.fatInk,
    ),
  );
}

/// A custom exercise retains its place in the sequence without implying
/// that a matching demonstration exists.
class TrainingIndexBadge extends StatelessWidget {
  const TrainingIndexBadge({super.key, required this.number});

  final int number;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Container(
      width: IconButtonSize.large.target,
      height: IconButtonSize.large.target,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.surf2,
        borderRadius: BorderRadius.circular(rControl),
      ),
      child: Text(
        '$number',
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5),
        style: AppType.display(18, color: t.ink2),
      ),
    );
  }
}
