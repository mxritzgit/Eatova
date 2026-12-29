import 'dart:convert';
import 'dart:io';

import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/training/exercise_catalog.dart';
import 'package:eatova/src/training/exercise_muscles.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the Puls legend matches the surface masks for every exercise', () {
    final masks =
        jsonDecode(File('tool/training/targets.json').readAsStringSync())
            as Map<String, dynamic>;
    expect(masks.keys, unorderedEquals(ExerciseMove.values.asNameMap().keys));
    for (final move in ExerciseMove.values) {
      final id = EnumName(move).name;
      final targets = move.muscleTargets;
      expect(targets.primary, isNotEmpty, reason: id);
      expect(
        {
          'primary': targets.primary.map((m) => m.name).toList(),
          'secondary': targets.secondary.map((m) => m.name).toList(),
        },
        masks[id],
        reason: id,
      );
      for (final l in [deL10n, enL10n]) {
        expect(move.pulsTitle(l), isNotEmpty);
        expect(move.pulsSubtitle(l), isNotEmpty);
        expect(move.muscleFocus(l), isNotEmpty);
        for (final muscle in [...targets.primary, ...targets.secondary]) {
          expect(muscle.label(l), isNotEmpty);
        }
      }
    }
  });
}
