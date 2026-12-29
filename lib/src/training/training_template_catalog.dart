part of 'exercise_catalog.dart';

const trainingTemplates = TrainingTemplate.values;

/// Local drafts only. The store assigns ownership and IDs upon adoption.
enum TrainingTemplate {
  homeStart(
    TrainingLevel.beginner,
    ExerciseGear.bodyweight,
    ExerciseMove.squat,
  ),
  dumbbellStart(
    TrainingLevel.beginner,
    ExerciseGear.dumbbells,
    ExerciseMove.gobletSquat,
  ),
  homeStrength(
    TrainingLevel.intermediate,
    ExerciseGear.bodyweight,
    ExerciseMove.pushUp,
  ),
  homePower(
    TrainingLevel.advanced,
    ExerciseGear.bodyweight,
    ExerciseMove.jumpingJacks,
  ),
  dumbbellSplit(
    TrainingLevel.advanced,
    ExerciseGear.dumbbells,
    ExerciseMove.dumbbellRow,
  );

  const TrainingTemplate(this.level, this.gear, this.illustration);

  final TrainingLevel level;
  final ExerciseGear gear;
  final ExerciseMove illustration;
  String get id => name;

  CoachTrainingProposal build(AppLocalizations l10n) {
    TrainingExercise reps(
      ExerciseMove move,
      int sets,
      int count, {
      int rest = 60,
    }) => TrainingExercise(
      name: move.name(l10n),
      notes: move.tip(l10n),
      sets: sets,
      reps: count,
      restSeconds: rest,
    );

    TrainingExercise timed(
      ExerciseMove move,
      int sets,
      int seconds, {
      int rest = 60,
    }) => TrainingExercise(
      name: move.name(l10n),
      notes: move.tip(l10n),
      sets: sets,
      durationSeconds: seconds,
      restSeconds: rest,
    );

    TrainingWorkout session(
      String title,
      String description,
      List<TrainingExercise> exercises,
    ) => TrainingWorkout(
      title: title,
      description: description,
      exercises: [
        timed(ExerciseMove.marchInPlace, 1, 300, rest: 30),
        ...exercises,
      ],
    );

    return switch (this) {
      TrainingTemplate.homeStart => CoachTrainingProposal(
        title: l10n.trainingTemplateHomeStartTitle,
        goal: l10n.trainingTemplateHomeStartGoal,
        description: l10n.trainingTemplateHomeStartDescription,
        sessionsPerWeek: 2,
        workouts: [
          session(
            l10n.trainingTemplateHomeStartATitle,
            l10n.trainingTemplateHomeStartADescription,
            [
              reps(ExerciseMove.squat, 2, 8),
              reps(ExerciseMove.wallPushUp, 2, 8),
              reps(ExerciseMove.gluteBridge, 2, 8),
              reps(ExerciseMove.proneWRaise, 2, 8),
              reps(ExerciseMove.birdDog, 2, 8),
            ],
          ),
          session(
            l10n.trainingTemplateHomeStartBTitle,
            l10n.trainingTemplateHomeStartBDescription,
            [
              reps(ExerciseMove.squat, 2, 8),
              reps(ExerciseMove.calfRaise, 2, 10),
              reps(ExerciseMove.kneePushUp, 2, 6),
              reps(ExerciseMove.proneWRaise, 2, 8),
              reps(ExerciseMove.gluteBridge, 2, 10),
              reps(ExerciseMove.deadBug, 2, 8),
            ],
          ),
        ],
      ),
      TrainingTemplate.dumbbellStart => CoachTrainingProposal(
        title: l10n.trainingTemplateDumbbellStartTitle,
        goal: l10n.trainingTemplateDumbbellStartGoal,
        description: l10n.trainingTemplateDumbbellStartDescription,
        sessionsPerWeek: 2,
        workouts: [
          session(
            l10n.trainingTemplateDumbbellStartATitle,
            l10n.trainingTemplateDumbbellStartADescription,
            [
              reps(ExerciseMove.gobletSquat, 2, 8, rest: 90),
              reps(ExerciseMove.dumbbellRow, 2, 8, rest: 90),
              reps(ExerciseMove.dumbbellFloorPress, 2, 8, rest: 90),
              reps(ExerciseMove.gluteBridge, 2, 10),
              reps(ExerciseMove.deadBug, 2, 8),
            ],
          ),
          session(
            l10n.trainingTemplateDumbbellStartBTitle,
            l10n.trainingTemplateDumbbellStartBDescription,
            [
              reps(ExerciseMove.gobletSquat, 2, 8, rest: 90),
              reps(ExerciseMove.shoulderPress, 2, 8, rest: 90),
              reps(ExerciseMove.dumbbellRow, 2, 10, rest: 90),
              reps(ExerciseMove.wallPushUp, 2, 10),
              reps(ExerciseMove.gluteBridge, 2, 10),
              reps(ExerciseMove.birdDog, 2, 8),
            ],
          ),
        ],
      ),
      TrainingTemplate.homeStrength => CoachTrainingProposal(
        title: l10n.trainingTemplateHomeStrengthTitle,
        goal: l10n.trainingTemplateHomeStrengthGoal,
        description: l10n.trainingTemplateHomeStrengthDescription,
        sessionsPerWeek: 3,
        workouts: [
          session(
            l10n.trainingTemplateHomeStrengthATitle,
            l10n.trainingTemplateHomeStrengthADescription,
            [
              reps(ExerciseMove.squat, 3, 12, rest: 75),
              reps(ExerciseMove.pushUp, 3, 6, rest: 90),
              reps(ExerciseMove.reverseLunge, 2, 12, rest: 75),
              reps(ExerciseMove.proneWRaise, 3, 10),
              timed(ExerciseMove.sidePlank, 2, 20),
            ],
          ),
          session(
            l10n.trainingTemplateHomeStrengthBTitle,
            l10n.trainingTemplateHomeStrengthBDescription,
            [
              reps(ExerciseMove.reverseLunge, 3, 12, rest: 75),
              reps(ExerciseMove.calfRaise, 3, 12),
              reps(ExerciseMove.kneePushUp, 3, 10),
              reps(ExerciseMove.singleLegBridge, 4, 8),
              reps(ExerciseMove.birdDog, 2, 10),
              timed(ExerciseMove.forearmPlank, 2, 25),
            ],
          ),
          session(
            l10n.trainingTemplateHomeStrengthCTitle,
            l10n.trainingTemplateHomeStrengthCDescription,
            [
              reps(ExerciseMove.lateralLunge, 3, 12, rest: 75),
              reps(ExerciseMove.pushUp, 3, 8, rest: 90),
              reps(ExerciseMove.gluteBridge, 3, 12),
              reps(ExerciseMove.proneWRaise, 3, 10),
              reps(ExerciseMove.shoulderTaps, 2, 12),
              reps(ExerciseMove.deadBug, 2, 10),
            ],
          ),
        ],
      ),
      TrainingTemplate.homePower => CoachTrainingProposal(
        title: l10n.trainingTemplateHomePowerTitle,
        goal: l10n.trainingTemplateHomePowerGoal,
        description: l10n.trainingTemplateHomePowerDescription,
        sessionsPerWeek: 3,
        workouts: [
          session(
            l10n.trainingTemplateHomePowerATitle,
            l10n.trainingTemplateHomePowerADescription,
            [
              reps(ExerciseMove.squat, 1, 8),
              reps(ExerciseMove.squatJump, 3, 4, rest: 120),
              reps(ExerciseMove.reverseLunge, 3, 16, rest: 90),
              reps(ExerciseMove.pushUp, 3, 10, rest: 90),
              reps(ExerciseMove.proneWRaise, 3, 12),
              timed(ExerciseMove.highKnees, 3, 20),
              timed(ExerciseMove.forearmPlank, 3, 30),
            ],
          ),
          session(
            l10n.trainingTemplateHomePowerBTitle,
            l10n.trainingTemplateHomePowerBDescription,
            [
              reps(ExerciseMove.lateralLunge, 3, 16, rest: 90),
              reps(ExerciseMove.pushUp, 3, 10, rest: 90),
              reps(ExerciseMove.singleLegBridge, 4, 10),
              reps(ExerciseMove.proneWRaise, 3, 12),
              reps(ExerciseMove.shoulderTaps, 3, 16),
              timed(ExerciseMove.sidePlank, 4, 25),
            ],
          ),
          session(
            l10n.trainingTemplateHomePowerCTitle,
            l10n.trainingTemplateHomePowerCDescription,
            [
              reps(ExerciseMove.squat, 1, 8),
              reps(ExerciseMove.squatJump, 3, 4, rest: 120),
              reps(ExerciseMove.pushUp, 3, 10, rest: 90),
              reps(ExerciseMove.proneWRaise, 3, 12),
              timed(ExerciseMove.jumpingJacks, 3, 30),
              timed(ExerciseMove.mountainClimbers, 3, 20),
              reps(ExerciseMove.deadBug, 2, 12),
            ],
          ),
        ],
      ),
      TrainingTemplate.dumbbellSplit => CoachTrainingProposal(
        title: l10n.trainingTemplateDumbbellSplitTitle,
        goal: l10n.trainingTemplateDumbbellSplitGoal,
        description: l10n.trainingTemplateDumbbellSplitDescription,
        sessionsPerWeek: 4,
        workouts: [
          session(
            l10n.trainingTemplateDumbbellSplitATitle,
            l10n.trainingTemplateDumbbellSplitADescription,
            [
              reps(ExerciseMove.dumbbellFloorPress, 3, 8, rest: 120),
              reps(ExerciseMove.dumbbellRow, 3, 10, rest: 120),
              reps(ExerciseMove.shoulderPress, 3, 8, rest: 90),
              reps(ExerciseMove.lateralRaise, 2, 12, rest: 75),
              reps(ExerciseMove.tricepsExtension, 2, 10, rest: 75),
              timed(ExerciseMove.forearmPlank, 2, 30),
            ],
          ),
          session(
            l10n.trainingTemplateDumbbellSplitBTitle,
            l10n.trainingTemplateDumbbellSplitBDescription,
            [
              reps(ExerciseMove.gobletSquat, 3, 10, rest: 120),
              reps(ExerciseMove.dumbbellDeadlift, 3, 8, rest: 120),
              reps(ExerciseMove.dumbbellReverseLunge, 3, 12, rest: 90),
              reps(ExerciseMove.calfRaise, 3, 15),
              reps(ExerciseMove.deadBug, 3, 12),
            ],
          ),
          session(
            l10n.trainingTemplateDumbbellSplitCTitle,
            l10n.trainingTemplateDumbbellSplitCDescription,
            [
              reps(ExerciseMove.dumbbellRow, 3, 8, rest: 120),
              reps(ExerciseMove.dumbbellFloorPress, 3, 10, rest: 120),
              reps(ExerciseMove.reverseFly, 3, 10, rest: 90),
              reps(ExerciseMove.pushUp, 2, 8, rest: 90),
              reps(ExerciseMove.bicepsCurl, 3, 10, rest: 75),
              timed(ExerciseMove.sidePlank, 4, 25),
            ],
          ),
          session(
            l10n.trainingTemplateDumbbellSplitDTitle,
            l10n.trainingTemplateDumbbellSplitDDescription,
            [
              reps(ExerciseMove.dumbbellDeadlift, 3, 10, rest: 120),
              reps(ExerciseMove.dumbbellReverseLunge, 3, 12, rest: 90),
              reps(ExerciseMove.gobletSquat, 3, 8, rest: 120),
              reps(ExerciseMove.singleLegBridge, 4, 10),
              reps(ExerciseMove.calfRaise, 3, 15),
              reps(ExerciseMove.birdDog, 2, 12),
            ],
          ),
        ],
      ),
    };
  }
}
