import '../l10n/l10n.dart';
import '../models/coach_training_proposal.dart';
import '../models/training_plan.dart';

part 'training_template_catalog.dart';

enum ExerciseGear { bodyweight, dumbbells }

enum TrainingLevel { beginner, intermediate, advanced }

enum ExerciseMove {
  marchInPlace(ExerciseGear.bodyweight, TrainingLevel.beginner),
  jumpingJacks(ExerciseGear.bodyweight, TrainingLevel.intermediate),
  highKnees(ExerciseGear.bodyweight, TrainingLevel.intermediate),
  squat(ExerciseGear.bodyweight, TrainingLevel.beginner),
  reverseLunge(ExerciseGear.bodyweight, TrainingLevel.intermediate),
  lateralLunge(ExerciseGear.bodyweight, TrainingLevel.intermediate),
  calfRaise(ExerciseGear.bodyweight, TrainingLevel.beginner),
  gluteBridge(ExerciseGear.bodyweight, TrainingLevel.beginner),
  singleLegBridge(ExerciseGear.bodyweight, TrainingLevel.intermediate),
  wallPushUp(ExerciseGear.bodyweight, TrainingLevel.beginner),
  kneePushUp(ExerciseGear.bodyweight, TrainingLevel.beginner),
  pushUp(ExerciseGear.bodyweight, TrainingLevel.intermediate),
  proneWRaise(ExerciseGear.bodyweight, TrainingLevel.beginner),
  birdDog(ExerciseGear.bodyweight, TrainingLevel.beginner),
  deadBug(ExerciseGear.bodyweight, TrainingLevel.beginner),
  forearmPlank(ExerciseGear.bodyweight, TrainingLevel.beginner),
  sidePlank(ExerciseGear.bodyweight, TrainingLevel.intermediate),
  shoulderTaps(ExerciseGear.bodyweight, TrainingLevel.intermediate),
  mountainClimbers(ExerciseGear.bodyweight, TrainingLevel.intermediate),
  squatJump(ExerciseGear.bodyweight, TrainingLevel.advanced),
  gobletSquat(ExerciseGear.dumbbells, TrainingLevel.beginner),
  dumbbellDeadlift(ExerciseGear.dumbbells, TrainingLevel.intermediate),
  dumbbellReverseLunge(ExerciseGear.dumbbells, TrainingLevel.intermediate),
  dumbbellRow(ExerciseGear.dumbbells, TrainingLevel.beginner),
  dumbbellFloorPress(ExerciseGear.dumbbells, TrainingLevel.beginner),
  shoulderPress(ExerciseGear.dumbbells, TrainingLevel.beginner),
  lateralRaise(ExerciseGear.dumbbells, TrainingLevel.beginner),
  bicepsCurl(ExerciseGear.dumbbells, TrainingLevel.beginner),
  tricepsExtension(ExerciseGear.dumbbells, TrainingLevel.intermediate),
  reverseFly(ExerciseGear.dumbbells, TrainingLevel.intermediate);

  const ExerciseMove(this.gear, this.level);

  final ExerciseGear gear;
  final TrainingLevel level;
}

extension ExerciseMoveDetails on ExerciseMove {
  String name(AppLocalizations l10n) => switch (this) {
    ExerciseMove.marchInPlace => l10n.trainingMoveMarchInPlaceName,
    ExerciseMove.jumpingJacks => l10n.trainingMoveJumpingJacksName,
    ExerciseMove.highKnees => l10n.trainingMoveHighKneesName,
    ExerciseMove.squat => l10n.trainingMoveSquatName,
    ExerciseMove.reverseLunge => l10n.trainingMoveReverseLungeName,
    ExerciseMove.lateralLunge => l10n.trainingMoveLateralLungeName,
    ExerciseMove.calfRaise => l10n.trainingMoveCalfRaiseName,
    ExerciseMove.gluteBridge => l10n.trainingMoveGluteBridgeName,
    ExerciseMove.singleLegBridge => l10n.trainingMoveSingleLegBridgeName,
    ExerciseMove.wallPushUp => l10n.trainingMoveWallPushUpName,
    ExerciseMove.kneePushUp => l10n.trainingMoveKneePushUpName,
    ExerciseMove.pushUp => l10n.trainingMovePushUpName,
    ExerciseMove.proneWRaise => l10n.trainingMoveProneWRaiseName,
    ExerciseMove.birdDog => l10n.trainingMoveBirdDogName,
    ExerciseMove.deadBug => l10n.trainingMoveDeadBugName,
    ExerciseMove.forearmPlank => l10n.trainingMoveForearmPlankName,
    ExerciseMove.sidePlank => l10n.trainingMoveSidePlankName,
    ExerciseMove.shoulderTaps => l10n.trainingMoveShoulderTapsName,
    ExerciseMove.mountainClimbers => l10n.trainingMoveMountainClimbersName,
    ExerciseMove.squatJump => l10n.trainingMoveSquatJumpName,
    ExerciseMove.gobletSquat => l10n.trainingMoveGobletSquatName,
    ExerciseMove.dumbbellDeadlift => l10n.trainingMoveDumbbellDeadliftName,
    ExerciseMove.dumbbellReverseLunge =>
      l10n.trainingMoveDumbbellReverseLungeName,
    ExerciseMove.dumbbellRow => l10n.trainingMoveDumbbellRowName,
    ExerciseMove.dumbbellFloorPress => l10n.trainingMoveDumbbellFloorPressName,
    ExerciseMove.shoulderPress => l10n.trainingMoveShoulderPressName,
    ExerciseMove.lateralRaise => l10n.trainingMoveLateralRaiseName,
    ExerciseMove.bicepsCurl => l10n.trainingMoveBicepsCurlName,
    ExerciseMove.tricepsExtension => l10n.trainingMoveTricepsExtensionName,
    ExerciseMove.reverseFly => l10n.trainingMoveReverseFlyName,
  };

  String instructions(AppLocalizations l10n) => switch (this) {
    ExerciseMove.marchInPlace => l10n.trainingMoveMarchInPlaceInstructions,
    ExerciseMove.jumpingJacks => l10n.trainingMoveJumpingJacksInstructions,
    ExerciseMove.highKnees => l10n.trainingMoveHighKneesInstructions,
    ExerciseMove.squat => l10n.trainingMoveSquatInstructions,
    ExerciseMove.reverseLunge => l10n.trainingMoveReverseLungeInstructions,
    ExerciseMove.lateralLunge => l10n.trainingMoveLateralLungeInstructions,
    ExerciseMove.calfRaise => l10n.trainingMoveCalfRaiseInstructions,
    ExerciseMove.gluteBridge => l10n.trainingMoveGluteBridgeInstructions,
    ExerciseMove.singleLegBridge =>
      l10n.trainingMoveSingleLegBridgeInstructions,
    ExerciseMove.wallPushUp => l10n.trainingMoveWallPushUpInstructions,
    ExerciseMove.kneePushUp => l10n.trainingMoveKneePushUpInstructions,
    ExerciseMove.pushUp => l10n.trainingMovePushUpInstructions,
    ExerciseMove.proneWRaise => l10n.trainingMoveProneWRaiseInstructions,
    ExerciseMove.birdDog => l10n.trainingMoveBirdDogInstructions,
    ExerciseMove.deadBug => l10n.trainingMoveDeadBugInstructions,
    ExerciseMove.forearmPlank => l10n.trainingMoveForearmPlankInstructions,
    ExerciseMove.sidePlank => l10n.trainingMoveSidePlankInstructions,
    ExerciseMove.shoulderTaps => l10n.trainingMoveShoulderTapsInstructions,
    ExerciseMove.mountainClimbers =>
      l10n.trainingMoveMountainClimbersInstructions,
    ExerciseMove.squatJump => l10n.trainingMoveSquatJumpInstructions,
    ExerciseMove.gobletSquat => l10n.trainingMoveGobletSquatInstructions,
    ExerciseMove.dumbbellDeadlift =>
      l10n.trainingMoveDumbbellDeadliftInstructions,
    ExerciseMove.dumbbellReverseLunge =>
      l10n.trainingMoveDumbbellReverseLungeInstructions,
    ExerciseMove.dumbbellRow => l10n.trainingMoveDumbbellRowInstructions,
    ExerciseMove.dumbbellFloorPress =>
      l10n.trainingMoveDumbbellFloorPressInstructions,
    ExerciseMove.shoulderPress => l10n.trainingMoveShoulderPressInstructions,
    ExerciseMove.lateralRaise => l10n.trainingMoveLateralRaiseInstructions,
    ExerciseMove.bicepsCurl => l10n.trainingMoveBicepsCurlInstructions,
    ExerciseMove.tricepsExtension =>
      l10n.trainingMoveTricepsExtensionInstructions,
    ExerciseMove.reverseFly => l10n.trainingMoveReverseFlyInstructions,
  };

  String tip(AppLocalizations l10n) => switch (this) {
    ExerciseMove.marchInPlace => l10n.trainingMoveMarchInPlaceTip,
    ExerciseMove.jumpingJacks => l10n.trainingMoveJumpingJacksTip,
    ExerciseMove.highKnees => l10n.trainingMoveHighKneesTip,
    ExerciseMove.squat => l10n.trainingMoveSquatTip,
    ExerciseMove.reverseLunge => l10n.trainingMoveReverseLungeTip,
    ExerciseMove.lateralLunge => l10n.trainingMoveLateralLungeTip,
    ExerciseMove.calfRaise => l10n.trainingMoveCalfRaiseTip,
    ExerciseMove.gluteBridge => l10n.trainingMoveGluteBridgeTip,
    ExerciseMove.singleLegBridge => l10n.trainingMoveSingleLegBridgeTip,
    ExerciseMove.wallPushUp => l10n.trainingMoveWallPushUpTip,
    ExerciseMove.kneePushUp => l10n.trainingMoveKneePushUpTip,
    ExerciseMove.pushUp => l10n.trainingMovePushUpTip,
    ExerciseMove.proneWRaise => l10n.trainingMoveProneWRaiseTip,
    ExerciseMove.birdDog => l10n.trainingMoveBirdDogTip,
    ExerciseMove.deadBug => l10n.trainingMoveDeadBugTip,
    ExerciseMove.forearmPlank => l10n.trainingMoveForearmPlankTip,
    ExerciseMove.sidePlank => l10n.trainingMoveSidePlankTip,
    ExerciseMove.shoulderTaps => l10n.trainingMoveShoulderTapsTip,
    ExerciseMove.mountainClimbers => l10n.trainingMoveMountainClimbersTip,
    ExerciseMove.squatJump => l10n.trainingMoveSquatJumpTip,
    ExerciseMove.gobletSquat => l10n.trainingMoveGobletSquatTip,
    ExerciseMove.dumbbellDeadlift => l10n.trainingMoveDumbbellDeadliftTip,
    ExerciseMove.dumbbellReverseLunge =>
      l10n.trainingMoveDumbbellReverseLungeTip,
    ExerciseMove.dumbbellRow => l10n.trainingMoveDumbbellRowTip,
    ExerciseMove.dumbbellFloorPress => l10n.trainingMoveDumbbellFloorPressTip,
    ExerciseMove.shoulderPress => l10n.trainingMoveShoulderPressTip,
    ExerciseMove.lateralRaise => l10n.trainingMoveLateralRaiseTip,
    ExerciseMove.bicepsCurl => l10n.trainingMoveBicepsCurlTip,
    ExerciseMove.tricepsExtension => l10n.trainingMoveTricepsExtensionTip,
    ExerciseMove.reverseFly => l10n.trainingMoveReverseFlyTip,
  };

  String area(AppLocalizations l10n) => switch (this) {
    ExerciseMove.marchInPlace ||
    ExerciseMove.jumpingJacks ||
    ExerciseMove.highKnees ||
    ExerciseMove.mountainClimbers => l10n.trainingMoveAreaCardio,
    ExerciseMove.squat ||
    ExerciseMove.reverseLunge ||
    ExerciseMove.lateralLunge ||
    ExerciseMove.squatJump ||
    ExerciseMove.gobletSquat ||
    ExerciseMove.dumbbellReverseLunge => l10n.trainingMoveAreaLegs,
    ExerciseMove.calfRaise => l10n.trainingMoveAreaCalves,
    ExerciseMove.gluteBridge ||
    ExerciseMove.singleLegBridge => l10n.trainingMoveAreaGlutes,
    ExerciseMove.wallPushUp ||
    ExerciseMove.kneePushUp ||
    ExerciseMove.pushUp ||
    ExerciseMove.dumbbellFloorPress => l10n.trainingMoveAreaChest,
    ExerciseMove.proneWRaise ||
    ExerciseMove.dumbbellRow ||
    ExerciseMove.reverseFly => l10n.trainingMoveAreaUpperBack,
    ExerciseMove.birdDog ||
    ExerciseMove.deadBug ||
    ExerciseMove.forearmPlank ||
    ExerciseMove.sidePlank ||
    ExerciseMove.shoulderTaps => l10n.trainingMoveAreaCore,
    ExerciseMove.dumbbellDeadlift => l10n.trainingMoveAreaPosterior,
    ExerciseMove.shoulderPress ||
    ExerciseMove.lateralRaise => l10n.trainingMoveAreaShoulders,
    ExerciseMove.bicepsCurl ||
    ExerciseMove.tricepsExtension => l10n.trainingMoveAreaArms,
  };
}

/// Match whole exercise names only. Extra qualifiers often describe a different
/// movement or equipment, e.g. a barbell squat or a one-arm row.
ExerciseMove? exerciseForName(String name) => _byName[_nameKey(name)];

final _separators = RegExp(r'[\s\-‐‑–]+');

String _nameKey(String name) => name
    .toLowerCase()
    .replaceAll(_separators, '')
    .replaceAll('ä', 'ae')
    .replaceAll('ö', 'oe')
    .replaceAll('ü', 'ue')
    .replaceAll('ß', 'ss');

// A saved plan can outlive a language change. Never rewrite its name or ID.
final Map<String, ExerciseMove> _byName = {
  for (final entry in _aliases.entries)
    for (final alias in entry.value) _nameKey(alias): entry.key,
  for (final move in ExerciseMove.values) ...{
    _nameKey(move.name(deL10n)): move,
    _nameKey(move.name(enL10n)): move,
  },
};

const _aliases = <ExerciseMove, List<String>>{
  ExerciseMove.marchInPlace: [
    'Marschieren auf der Stelle',
    'Auf der Stelle gehen',
    'Marching in place',
    'March on the spot',
    'Marching on the spot',
  ],
  ExerciseMove.jumpingJacks: ['Hampelmänner', 'Jumping jack'],
  ExerciseMove.highKnees: [
    'Kniehebelauf auf der Stelle',
    'High knee run',
    'Running high knees',
  ],
  ExerciseMove.squat: [
    'Kniebeugen',
    'Squats',
    'Bodyweight squat',
    'Bodyweight squats',
    'Air squat',
    'Air squats',
    'Kniebeuge ohne Gewicht',
    'Kniebeugen ohne Gewicht',
  ],
  ExerciseMove.reverseLunge: [
    'Ausfallschritte rückwärts',
    'Rückwärtsausfallschritt',
    'Rückwärtsausfallschritte',
    'Reverse lunges',
    'Backward lunge',
    'Backward lunges',
  ],
  ExerciseMove.lateralLunge: [
    'Seitliche Ausfallschritte',
    'Ausfallschritt seitwärts',
    'Ausfallschritte seitwärts',
    'Lateral lunges',
    'Side lunge',
    'Side lunges',
  ],
  ExerciseMove.calfRaise: [
    'Wadenheben im Stand',
    'Stehendes Wadenheben',
    'Calf raises',
    'Standing calf raise',
    'Standing calf raises',
    'Heel raises',
    'Heel raise',
  ],
  ExerciseMove.gluteBridge: [
    'Glute bridges',
    'Gluteusbrücke',
    'Gesäßbrücke',
    'Hüftheben in Rückenlage',
    'Beckenheben in Rückenlage',
  ],
  ExerciseMove.singleLegBridge: [
    'Beckenheben einbeinig',
    'Einbeinige Gesäßbrücke',
    'Single leg bridge',
    'Single leg bridges',
    'Single leg glute bridges',
  ],
  ExerciseMove.wallPushUp: [
    'Wandliegestütze',
    'Liegestütz an der Wand',
    'Liegestütze an der Wand',
    'Wall push-ups',
    'Wall press-up',
    'Wall press-ups',
  ],
  ExerciseMove.kneePushUp: [
    'Liegestütze auf den Knien',
    'Knieliegestütze',
    'Knieliegestütz',
    'Knee push-ups',
    'Kneeling push-up',
    'Kneeling push-ups',
    'Push-ups on knees',
  ],
  ExerciseMove.pushUp: ['Liegestütze', 'Push-ups', 'Press-up', 'Press-ups'],
  ExerciseMove.proneWRaise: ['W-Heben', 'Prone W raises', 'Prone W'],
  ExerciseMove.birdDog: ['Bird dogs', 'Diagonalstrecken im Vierfüßlerstand'],
  ExerciseMove.deadBug: ['Dead bugs', 'Käferübung', 'Toter Käfer'],
  ExerciseMove.forearmPlank: [
    'Unterarmstütze',
    'Plank',
    'Planks',
    'Forearm planks',
    'Elbow plank',
    'Elbow planks',
  ],
  ExerciseMove.sidePlank: [
    'Seitlicher Unterarmstütz',
    'Seitlicher Plank',
    'Seitplank',
    'Side planks',
    'Forearm side plank',
  ],
  ExerciseMove.shoulderTaps: [
    'Shoulder tap',
    'Shoulder taps',
    'Plank shoulder tap',
    'Schultertippen im Liegestütz',
    'Schultertippen in der Plank',
  ],
  ExerciseMove.mountainClimbers: ['Mountain climber', 'Bergsteigerübung'],
  ExerciseMove.squatJump: [
    'Sprungkniebeugen',
    'Kniebeuge mit Sprung',
    'Kniebeugen mit Sprung',
    'Squat jumps',
    'Jump squat',
    'Jump squats',
  ],
  ExerciseMove.gobletSquat: [
    'Goblet squats',
    'Goblet Kniebeuge',
    'Goblet Kniebeugen',
    'Dumbbell goblet squat',
    'Dumbbell goblet squats',
  ],
  ExerciseMove.dumbbellDeadlift: [
    'Dumbbell Romanian deadlifts',
    'DB RDL',
    'DB RDLs',
    'Kurzhantel RDL',
    'RDL mit Kurzhanteln',
    'Dumbbell RDL',
    'Dumbbell RDLs',
  ],
  ExerciseMove.dumbbellReverseLunge: [
    'Ausfallschritte rückwärts mit Kurzhanteln',
    'Rückwärtsausfallschritte mit Kurzhanteln',
    'Dumbbell reverse lunges',
    'Reverse lunge with dumbbells',
    'Reverse lunges with dumbbells',
  ],
  ExerciseMove.dumbbellRow: [
    'Kurzhantelrudern vorgebeugt',
    'Vorgebeugtes Rudern mit Kurzhanteln',
    'Beidarmiges Kurzhantelrudern',
    'Rudern mit zwei Kurzhanteln',
    'Bent-over dumbbell rows',
    'Dumbbell bent-over row',
    'Dumbbell bent-over rows',
    'Dumbbell row',
    'Dumbbell rows',
  ],
  ExerciseMove.dumbbellFloorPress: [
    'Kurzhantel Floor Press',
    'Floor Press mit Kurzhanteln',
    'Kurzhantel Bankdrücken am Boden',
    'Dumbbell floor presses',
    'DB floor press',
    'DB floor presses',
    'Floor press with dumbbells',
  ],
  ExerciseMove.shoulderPress: [
    'Kurzhantel Schulterdrücken',
    'Schulterdrücken mit Kurzhanteln im Stehen',
    'Stehendes Schulterdrücken mit Kurzhanteln',
    'Dumbbell shoulder presses',
    'Dumbbell overhead press',
    'DB shoulder press',
  ],
  ExerciseMove.lateralRaise: [
    'Kurzhantelseitheben',
    'Dumbbell lateral raises',
    'DB lateral raise',
    'DB lateral raises',
    'Lateral raises with dumbbells',
  ],
  ExerciseMove.bicepsCurl: [
    'Bizepscurls mit Kurzhanteln',
    'Kurzhantelcurl',
    'Kurzhantelcurls',
    'Kurzhantel Bizepscurl',
    'Kurzhantel Bizepscurls',
    'Dumbbell bicep curl',
    'Dumbbell bicep curls',
    'Dumbbell biceps curls',
    'Dumbbell curls',
    'Dumbbell curl',
  ],
  ExerciseMove.tricepsExtension: [
    'Trizepsstrecken mit Kurzhantel über Kopf',
    'Überkopf Trizepsstrecken mit Kurzhantel',
    'Overhead dumbbell triceps extensions',
    'Dumbbell overhead triceps extension',
    'Dumbbell overhead triceps extensions',
  ],
  ExerciseMove.reverseFly: [
    'Reverse Flys mit Kurzhanteln',
    'Reverse Flies mit Kurzhanteln',
    'Vorgebeugtes Seitheben mit Kurzhanteln',
    'Dumbbell reverse flies',
    'Dumbbell reverse flys',
    'Dumbbell rear delt fly',
    'Dumbbell rear delt flies',
    'Dumbbell reverse flyes',
  ],
};
