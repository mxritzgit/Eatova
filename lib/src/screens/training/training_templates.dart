import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../models/coach_training_proposal.dart';
import '../../models/training_plan.dart';
import '../../services/sync_error_messages.dart';
import '../../services/uuid.dart';
import '../../theme/app_tokens.dart';
import '../../training/exercise_catalog.dart';
import '../../widgets/common/lively.dart';
import '../../widgets/design/design.dart';
import 'exercise_demo.dart' show ExerciseIllustration, gearLabel, levelLabel;
import 'exercise_library.dart';
import 'training_overview_widgets.dart';
import 'training_plan_editor.dart';
import 'training_studio_widgets.dart';

/// The first visit leads with a ready-made plan, with demos available
/// independently of choosing or saving one.
class TrainingTemplateWelcome extends StatelessWidget {
  const TrainingTemplateWelcome({super.key, required this.onBrowse});

  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = context.t;
    return TrainingHeroCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Illustrated(
            move: trainingTemplates.first.illustration,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HeadingSemantics.wrapping(
                  l10n.trainingPageEmptyTitle,
                  level: 2,
                  textScaler: trainingHeadingScaler(context),
                  style: AppType.display(30, color: t.ink, height: 1.1),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.trainingPageEmptyBody,
                  style: AppType.callout(t.ink2),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          TrainingStartButton(
            key: const ValueKey('training-open-templates'),
            label: l10n.trainingTemplateBrowse(trainingTemplates.length),
            icon: AppIcons.menuBook,
            onPressed: onBrowse,
          ),
          const SizedBox(height: 10),
          SoftPillButton(
            key: const ValueKey('training-open-exercises'),
            label: l10n.trainingExerciseBrowse,
            icon: AppIcons.exerciseDemo,
            size: SoftPillSize.regular,
            tone: SoftPillTone.neutral,
            expand: true,
            onTap: () => showExerciseLibrary(context),
          ),
        ],
      ),
    );
  }
}

class TrainingTemplates extends StatelessWidget {
  const TrainingTemplates({super.key, required this.onCreatePlan});

  final Future<SyncDelivery> Function(TrainingPlan) onCreatePlan;

  Future<void> _preview(
    BuildContext context,
    CoachTrainingProposal draft,
  ) async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    // One id across retries. The editor owns validation, busy state and
    // explicit confirmation. The store saves and selects in one mutation.
    final id = uuidV4();
    final saved = await showTrainingPlanEditor(
      context,
      initialDraft: draft,
      onSave: (edited) => onCreatePlan(TrainingPlan(id: id, proposal: edited)),
    );
    if (saved && context.mounted) finishOwnRoute(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SafeArea(
      top: false,
      child: CustomScrollView(
        slivers: [
          PinnedHeaderSliver(
            child: ColoredBox(
              color: context.t.bg,
              child: SheetHeader(
                title: l10n.demoPlansTitle,
                closeKey: const ValueKey('training-templates-close'),
                onClose: () => Navigator.pop(context),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final template in trainingTemplates)
                  _card(context, template, template.build(l10n)),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(
    BuildContext context,
    TrainingTemplate template,
    CoachTrainingProposal draft,
  ) {
    final t = context.t;
    final l10n = context.l10n;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          levelLabel(l10n, template.level),
          style: AppType.caption(t.accentText),
        ),
        const SizedBox(height: 6),
        Text(draft.title, style: AppType.title2(t.ink)),
        const SizedBox(height: 8),
        Text(gearLabel(l10n, template.gear), style: AppType.subhead(t.ink2)),
        if (draft.sessionsPerWeek case final count?)
          Text(
            l10n.trainingPageSessionsPerWeekValue(count),
            style: AppType.subhead(t.ink2),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: MergeSemantics(
        child: Semantics(
          button: true,
          child: PressScale(
            scale: kPressScaleCard,
            child: Material(
              color: t.surf,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(rCard),
                side: BorderSide(color: t.cardBorder),
              ),
              child: InkWell(
                key: ValueKey('training-template-${template.id}'),
                onTap: () => _preview(context, draft),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(kCardInset, 8, 10, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: _Illustrated(
                          move: template.illustration,
                          child: details,
                        ),
                      ),
                      Icon(
                        AppIcons.chevronRight,
                        color: t.ink2,
                        size: AppIconSize.standard,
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

/// The pose sits on the card itself. Give long titles the full width when
/// the text column would be too narrow for a word like "Sprungkraft".
class _Illustrated extends StatelessWidget {
  const _Illustrated({required this.move, required this.child});

  final ExerciseMove move;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final artWidth = (box.maxWidth * 0.4).clamp(88.0, 144.0);
      final textWidth = box.maxWidth - artWidth - kSpace8;
      final art = SizedBox(
        width: artWidth,
        height: 124,
        child: ExerciseIllustration(move: move),
      );
      if (textWidth < MediaQuery.textScalerOf(context).scale(14) * 8) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            art,
            const SizedBox(height: kSpace8),
            child,
          ],
        );
      }
      return Row(
        children: [
          Expanded(child: child),
          const SizedBox(width: kSpace8),
          art,
        ],
      );
    },
  );
}
