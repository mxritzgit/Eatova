import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/l10n.dart';
import '../../../models/training_insights.dart' show TrainingRecord;
import '../../../models/training_plan.dart';
import '../../../theme/app_tokens.dart';
import '../../../widgets/design/design.dart';
import '../training_overview_widgets.dart' show TrainingRecordList;
import 'player_header.dart' show PlayerElapsed, PlayerSetProgress;
import 'puls.dart';

enum PlayerFinishChoice {
  /// Save the completed sets; open sets count as skipped.
  save,

  /// Log the open sets with the values shown, then save. Needs valid values
  /// in the active row: its field reports only valid input, so an invalid
  /// one would be logged with the last valid value instead.
  logRest,

  /// Discard the workout (only offered with no completed set).
  discard,

  /// Close the sheet and keep going.
  keepTraining,
}

/// The finish sheet (spec A7): summary, note and an honest primary action.
/// With open sets the primary saves only what was done; with no completed
/// set there is nothing to save, only Discard or Keep training.
/// [valuesValid] covers the completed sets, [activeValid] the active row.
/// [records] are those the completed sets set; logging the open sets can
/// only add to them.
Future<PlayerFinishChoice?> showPlayerFinishSheet(
  BuildContext context, {
  String? workoutTitle,
  required ValueListenable<int?> elapsed,
  required int completed,
  required int skipped,
  required int open,
  required int total,
  required bool valuesValid,
  required bool activeValid,
  required TextEditingController note,
  required VoidCallback onNoteChanged,
  List<TrainingRecord> records = const [],
}) => showEatovaSheet<PlayerFinishChoice>(
  context,
  _FinishSheet(
    workoutTitle: workoutTitle,
    elapsed: elapsed,
    completed: completed,
    skipped: skipped,
    open: open,
    total: total,
    valuesValid: valuesValid,
    activeValid: activeValid,
    note: note,
    onNoteChanged: onNoteChanged,
    records: records,
  ),
);

class _FinishSheet extends StatelessWidget {
  const _FinishSheet({
    this.workoutTitle,
    required this.elapsed,
    required this.completed,
    required this.skipped,
    required this.open,
    required this.total,
    required this.valuesValid,
    required this.activeValid,
    required this.note,
    required this.onNoteChanged,
    required this.records,
  });

  final String? workoutTitle;
  final ValueListenable<int?> elapsed;
  final int completed;
  final int skipped;
  final int open;
  final int total;
  final bool valuesValid;
  final bool activeValid;
  final TextEditingController note;
  final VoidCallback onNoteChanged;
  final List<TrainingRecord> records;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = context.t;
    final nothing = completed == 0;
    void choose(PlayerFinishChoice choice) => Navigator.of(context).pop(choice);

    Widget secondary(
      String id,
      String label,
      PlayerFinishChoice choice, {
      bool enabled = true,
    }) => SoftPillButton(
      key: ValueKey('training-finish-$id'),
      label: label,
      onTap: enabled ? () => choose(choice) : null,
      tone: switch (choice) {
        PlayerFinishChoice.discard => SoftPillTone.danger,
        PlayerFinishChoice.keepTraining when !nothing => SoftPillTone.quiet,
        _ => SoftPillTone.neutral,
      },
      expand: true,
    );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('training-finish-sheet'),
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HeadingSemantics(
              level: 1,
              child: Text(
                l.trainingTimerFinish,
                style: Puls.text(
                  26,
                  weight: FontWeight.w700,
                  spacing: -1,
                  height: 1.18,
                ),
              ),
            ),
            if (workoutTitle case final title?) ...[
              const SizedBox(height: kSpace8),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: kSpace12,
                runSpacing: kSpace4,
                children: [
                  Text(title, style: Puls.text(14, color: Puls.muted)),
                  if (elapsed.value != null) PlayerElapsed(elapsed: elapsed),
                ],
              ),
            ],
            const SizedBox(height: kSpace20),
            _Result(
              completed: completed,
              skipped: skipped,
              open: open,
              total: total,
            ),
            const SizedBox(height: 16),
            if (nothing)
              Text(
                l.trainingTimerNothingDone,
                style: AppType.ui(14, color: t.ink, height: 1.4),
              )
            else ...[
              if (records.isNotEmpty) ...[
                TrainingRecordList(
                  key: const ValueKey('training-finish-records'),
                  records: records,
                ),
                const SizedBox(height: 16),
              ],
              SheetField(
                controller: note,
                fieldKey: const ValueKey('training-history-note'),
                label: l.trainingHistoryNote,
                semanticLabel: l.trainingHistoryNote,
                hint: l.trainingActualOptional,
                maxLines: 3,
                inputFormatters: [TrainingNoteFormatter()],
                onChanged: (_) => onNoteChanged(),
              ),
              if (!valuesValid) ...[
                SignalNote(
                  l.trainingActualMissing,
                  tone: t.warning,
                  icon: AppIcons.warning,
                  boxed: true,
                ),
                const SizedBox(height: 12),
              ],
              PrimaryActionButton(
                key: const ValueKey('training-finish-save'),
                label: open == 0
                    ? l.trainingTimerSaveWorkout
                    : l.trainingTimerSaveSets(completed),
                icon: AppIcons.check,
                onTap: valuesValid
                    ? () => choose(PlayerFinishChoice.save)
                    : null,
              ),
              if (open > 0) ...[
                const SizedBox(height: 8),
                // Saving the done sets skips the active row; logging the rest
                // records it, so it needs its own reason when disabled.
                // The same boxed note as the missing values above.
                if (valuesValid && !activeValid) ...[
                  SignalNote(
                    l.trainingTimerLogRestInvalid,
                    key: const ValueKey('training-finish-log-rest-invalid'),
                    tone: t.warning,
                    icon: AppIcons.warning,
                    boxed: true,
                  ),
                  const SizedBox(height: 8),
                ],
                secondary(
                  'log-rest',
                  l.trainingTimerLogRest,
                  PlayerFinishChoice.logRest,
                  enabled: valuesValid && activeValid,
                ),
              ],
            ],
            const SizedBox(height: 8),
            if (nothing) ...[
              secondary(
                'discard',
                l.trainingTimerDiscard,
                PlayerFinishChoice.discard,
              ),
              const SizedBox(height: 8),
            ],
            secondary(
              'keep',
              l.trainingTimerKeepTraining,
              PlayerFinishChoice.keepTraining,
            ),
          ],
        ),
      ),
    );
  }
}

/// The count and the progress track repeat the spoken summary visually.
/// An open set becomes skipped only after a choice has been made.
class _Result extends StatelessWidget {
  const _Result({
    required this.completed,
    required this.total,
    required this.skipped,
    required this.open,
  });

  final int completed;
  final int total;
  final int skipped;
  final int open;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Container(
      padding: const EdgeInsets.all(kSpace16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: Puls.soft,
        border: Border.all(color: Puls.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: kSpace12,
        children: [
          ExcludeSemantics(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text.rich(
                TextSpan(
                  text: '$completed',
                  children: [
                    TextSpan(
                      text: ' / $total',
                      style: const TextStyle(color: Puls.muted),
                    ),
                  ],
                ),
                style: Puls.text(
                  48,
                  weight: FontWeight.w700,
                  color: Puls.mint,
                  spacing: -2,
                  height: 1.05,
                ),
              ),
            ),
          ),
          PlayerSetProgress(done: completed, total: total),
          Text(
            [
              l.trainingTimerProgress(completed, total),
              if (skipped > 0) l.trainingTimerSkipped(skipped),
              if (open > 0) l.trainingTimerOpenSets(open),
            ].join(' · '),
            key: const ValueKey('training-finish-summary'),
            textAlign: TextAlign.center,
            style: Puls.text(14, weight: FontWeight.w500, height: 1.4),
          ),
        ],
      ),
    );
  }
}

/// The model and Postgres count code points; retain whole characters.
class TrainingNoteFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.runes.length <= TrainingLimits.notesMaxLength) {
      return newValue;
    }
    var length = 0;
    final text = newValue.text.characters.takeWhile((character) {
      length += character.runes.length;
      return length <= TrainingLimits.notesMaxLength;
    }).join();
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: newValue.selection.extentOffset.clamp(0, text.length),
      ),
    );
  }
}
