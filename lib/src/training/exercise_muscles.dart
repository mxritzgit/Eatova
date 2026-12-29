import '../l10n/l10n.dart';
import 'exercise_catalog.dart';

/// Names match the surface masks in tool/training/targets.json.
enum ExerciseMuscle {
  delts,
  rearDelts,
  biceps,
  triceps,
  forearms,
  chest,
  abs,
  obliques,
  lats,
  back,
  traps,
  quads,
  calves,
  hamstrings,
  adductors,
  glutes;

  String label(AppLocalizations l) => switch (this) {
    delts => l.trainingMoveAreaShoulders,
    rearDelts => l.trainingMuscleRearDelts,
    biceps => l.trainingMuscleBiceps,
    triceps => l.trainingMuscleTriceps,
    forearms => l.trainingMuscleForearms,
    chest => l.trainingMuscleChest,
    abs => l.trainingMuscleAbs,
    obliques => l.trainingMuscleObliques,
    lats => l.trainingMuscleLats,
    back => l.trainingMuscleBack,
    traps => l.trainingMuscleTraps,
    quads => l.trainingMuscleQuads,
    calves => l.trainingMoveAreaCalves,
    hamstrings => l.trainingMuscleHamstrings,
    adductors => l.trainingMuscleAdductors,
    glutes => l.trainingMoveAreaGlutes,
  };
}

final class MuscleTargets {
  const MuscleTargets(this.primary, [this.secondary = const []]);

  final List<ExerciseMuscle> primary;
  final List<ExerciseMuscle> secondary;
}

extension ExerciseMuscles on ExerciseMove {
  /// One entry per distinct activation pattern, without runtime asset I/O.
  MuscleTargets get muscleTargets => switch (this) {
    ExerciseMove.marchInPlace => const MuscleTargets(
      [ExerciseMuscle.quads, ExerciseMuscle.calves],
      [ExerciseMuscle.glutes],
    ),
    ExerciseMove.jumpingJacks => const MuscleTargets(
      [ExerciseMuscle.calves, ExerciseMuscle.delts],
      [ExerciseMuscle.glutes, ExerciseMuscle.quads],
    ),
    ExerciseMove.highKnees => const MuscleTargets(
      [ExerciseMuscle.quads, ExerciseMuscle.calves],
      [ExerciseMuscle.abs, ExerciseMuscle.glutes],
    ),
    ExerciseMove.squat => const MuscleTargets(
      [ExerciseMuscle.quads, ExerciseMuscle.glutes],
      [ExerciseMuscle.adductors],
    ),
    ExerciseMove.reverseLunge ||
    ExerciseMove.dumbbellReverseLunge => const MuscleTargets(
      [ExerciseMuscle.quads, ExerciseMuscle.glutes],
      [ExerciseMuscle.hamstrings],
    ),
    ExerciseMove.lateralLunge => const MuscleTargets(
      [ExerciseMuscle.quads, ExerciseMuscle.adductors],
      [ExerciseMuscle.glutes],
    ),
    ExerciseMove.calfRaise => const MuscleTargets([ExerciseMuscle.calves]),
    ExerciseMove.gluteBridge => const MuscleTargets(
      [ExerciseMuscle.glutes],
      [ExerciseMuscle.hamstrings],
    ),
    ExerciseMove.singleLegBridge => const MuscleTargets(
      [ExerciseMuscle.glutes],
      [ExerciseMuscle.hamstrings, ExerciseMuscle.obliques],
    ),
    ExerciseMove.wallPushUp ||
    ExerciseMove.kneePushUp ||
    ExerciseMove.pushUp ||
    ExerciseMove.dumbbellFloorPress => const MuscleTargets(
      [ExerciseMuscle.chest],
      [ExerciseMuscle.triceps, ExerciseMuscle.delts],
    ),
    ExerciseMove.proneWRaise => const MuscleTargets(
      [ExerciseMuscle.traps, ExerciseMuscle.rearDelts],
      [ExerciseMuscle.back],
    ),
    ExerciseMove.birdDog => const MuscleTargets(
      [ExerciseMuscle.back, ExerciseMuscle.glutes],
      [ExerciseMuscle.abs, ExerciseMuscle.obliques],
    ),
    ExerciseMove.deadBug => const MuscleTargets(
      [ExerciseMuscle.abs],
      [ExerciseMuscle.obliques],
    ),
    ExerciseMove.forearmPlank => const MuscleTargets(
      [ExerciseMuscle.abs, ExerciseMuscle.obliques],
      [ExerciseMuscle.glutes],
    ),
    ExerciseMove.sidePlank => const MuscleTargets(
      [ExerciseMuscle.obliques],
      [ExerciseMuscle.glutes, ExerciseMuscle.delts],
    ),
    ExerciseMove.shoulderTaps => const MuscleTargets(
      [ExerciseMuscle.obliques, ExerciseMuscle.abs],
      [ExerciseMuscle.delts],
    ),
    ExerciseMove.mountainClimbers => const MuscleTargets(
      [ExerciseMuscle.abs],
      [ExerciseMuscle.obliques, ExerciseMuscle.delts, ExerciseMuscle.quads],
    ),
    ExerciseMove.squatJump => const MuscleTargets(
      [ExerciseMuscle.quads, ExerciseMuscle.glutes],
      [ExerciseMuscle.calves],
    ),
    ExerciseMove.gobletSquat => const MuscleTargets(
      [ExerciseMuscle.quads, ExerciseMuscle.glutes],
      [ExerciseMuscle.adductors, ExerciseMuscle.abs],
    ),
    ExerciseMove.dumbbellDeadlift => const MuscleTargets(
      [ExerciseMuscle.hamstrings, ExerciseMuscle.glutes],
      [ExerciseMuscle.back],
    ),
    ExerciseMove.dumbbellRow => const MuscleTargets(
      [ExerciseMuscle.lats, ExerciseMuscle.traps],
      [ExerciseMuscle.biceps, ExerciseMuscle.rearDelts],
    ),
    ExerciseMove.shoulderPress => const MuscleTargets(
      [ExerciseMuscle.delts],
      [ExerciseMuscle.triceps],
    ),
    ExerciseMove.lateralRaise => const MuscleTargets(
      [ExerciseMuscle.delts],
      [ExerciseMuscle.traps],
    ),
    ExerciseMove.bicepsCurl => const MuscleTargets(
      [ExerciseMuscle.biceps],
      [ExerciseMuscle.forearms],
    ),
    ExerciseMove.tricepsExtension => const MuscleTargets([
      ExerciseMuscle.triceps,
    ]),
    ExerciseMove.reverseFly => const MuscleTargets(
      [ExerciseMuscle.rearDelts],
      [ExerciseMuscle.traps],
    ),
  };

  String muscleFocus(AppLocalizations l) => switch (this) {
    ExerciseMove.marchInPlace || ExerciseMove.highKnees => l.trainingMuscleLegs,
    ExerciseMove.jumpingJacks => l.trainingMuscleCalvesShoulders,
    ExerciseMove.squat ||
    ExerciseMove.reverseLunge ||
    ExerciseMove.squatJump ||
    ExerciseMove.gobletSquat ||
    ExerciseMove.dumbbellReverseLunge => l.trainingMuscleThighsGlutes,
    ExerciseMove.lateralLunge => l.trainingMuscleThighs,
    ExerciseMove.proneWRaise => l.trainingMoveAreaUpperBack,
    ExerciseMove.birdDog => l.trainingMuscleBackGlutes,
    ExerciseMove.shoulderTaps => l.trainingMuscleAbs,
    ExerciseMove.dumbbellDeadlift => l.trainingMoveAreaPosterior,
    ExerciseMove.dumbbellRow => l.trainingMuscleBack,
    _ => muscleTargets.primary.first.label(l),
  };

  /// The variant and equipment move to the subtitle only for display.
  /// User-entered names and the lookup aliases are never rewritten.
  String pulsTitle(AppLocalizations l) => switch (this) {
    ExerciseMove.marchInPlace => l.trainingPulsMarch,
    ExerciseMove.reverseLunge ||
    ExerciseMove.lateralLunge ||
    ExerciseMove.dumbbellReverseLunge => l.trainingPulsLunge,
    ExerciseMove.singleLegBridge => l.trainingMoveGluteBridgeName,
    ExerciseMove.kneePushUp => l.trainingPulsKneePushUp,
    ExerciseMove.proneWRaise => l.trainingPulsWRaise,
    ExerciseMove.birdDog => l.trainingPulsBirdDog,
    ExerciseMove.shoulderTaps => l.trainingPulsShoulderTaps,
    ExerciseMove.dumbbellDeadlift => l.trainingPulsDeadlift,
    ExerciseMove.dumbbellRow => l.trainingPulsRow,
    ExerciseMove.dumbbellFloorPress => l.trainingPulsFloorPress,
    ExerciseMove.shoulderPress => l.trainingPulsShoulderPress,
    ExerciseMove.lateralRaise => l.trainingPulsLateralRaise,
    ExerciseMove.bicepsCurl => l.trainingPulsBicepsCurl,
    ExerciseMove.tricepsExtension => l.trainingPulsTricepsExtension,
    ExerciseMove.reverseFly => l.trainingPulsReverseFly,
    _ => name(l),
  };

  String pulsSubtitle(AppLocalizations l) {
    final variant = switch (this) {
      ExerciseMove.marchInPlace => l.trainingPulsInPlace,
      ExerciseMove.reverseLunge ||
      ExerciseMove.dumbbellReverseLunge => l.trainingPulsReverse,
      ExerciseMove.lateralLunge => l.trainingPulsLateral,
      ExerciseMove.singleLegBridge => l.trainingPulsSingleLeg,
      ExerciseMove.proneWRaise => l.trainingPulsProne,
      ExerciseMove.shoulderTaps => l.trainingPulsPlank,
      ExerciseMove.dumbbellDeadlift => l.trainingPulsRomanian,
      ExerciseMove.dumbbellRow => l.trainingPulsBentOver,
      ExerciseMove.tricepsExtension => l.trainingPulsOverhead,
      _ => muscleFocus(l),
    };
    final equipment = switch (this) {
      ExerciseMove.gobletSquat ||
      ExerciseMove.tricepsExtension => l.trainingPulsDumbbell,
      _ =>
        gear == ExerciseGear.dumbbells
            ? l.demoDumbbells
            : l.coachBriefBodyweight,
    };
    return '$variant · $equipment';
  }
}
