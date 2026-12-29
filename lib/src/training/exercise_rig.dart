import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'exercise_catalog.dart';

part 'exercise_painter.dart';

const _directory = 'assets/training/motion';
final _posters = _Grid(256, 256, 6, ExerciseMove.values.length);

// A poster is centered in a square tile. Keep the pose's own framing so a
// plank can fill a wide preview even before the motion atlas is available.
Rect _posterFrame(int index, Object? aspect) {
  final tile = _posters.tile(index);
  if (aspect == null) return tile;
  if (aspect is! num ||
      !aspect.isFinite ||
      aspect < 1 / tile.height ||
      aspect > tile.width) {
    throw const FormatException('Invalid exercise poster aspect');
  }
  final size = applyBoxFit(
    BoxFit.contain,
    Size(aspect.toDouble(), 1),
    tile.size,
  ).destination;
  return Alignment.center.inscribe(size, tile);
}

/// Only the small poster sheet and clip metadata live across demo sessions.
class ExerciseRig {
  ExerciseRig._(this.clips);
  final Map<ExerciseMove, ExerciseClip> clips;

  static ExerciseRig? _ready;
  static ExerciseRig? get ready => _ready;
  static final Future<ExerciseRig> shared = _load();

  static Future<ExerciseRig> _load() async {
    final Object? data = jsonDecode(
      await rootBundle.loadString('$_directory/index.json'),
    );
    if (data is! Map<String, dynamic> || data.length != _posters.count) {
      throw const FormatException('Incomplete exercise catalog');
    }

    final sheet = await _posters.load(rootBundle, 'posters.webp');
    try {
      final clips = <ExerciseMove, ExerciseClip>{};
      final used = <int>{};
      for (final move in ExerciseMove.values) {
        final spec = data[EnumName(move).name];
        if (spec
            case {
              'duration': final int ms,
              'poster': final num poster,
              'index': final int index,
              'views': [final primary, final alternate],
              'frames': final List<dynamic> frames,
            }
            when ms > 0 &&
                poster >= 0 &&
                poster < 1 &&
                index >= 0 &&
                index < _posters.count &&
                used.add(index)) {
          final first = _Grid.read(primary);
          final second = _Grid.read(alternate);
          if (frames.isEmpty ||
              frames.any(
                (i) =>
                    i is! int || i < 0 || i >= first.count || i >= second.count,
              )) {
            throw const FormatException('Invalid playback timeline');
          }
          clips[move] = ExerciseClip._(
            move,
            Duration(milliseconds: ms),
            poster.toDouble(),
            sheet,
            _posterFrame(index, spec['posterAspect']),
            first,
            second,
            List<int>.unmodifiable(frames.cast<int>()),
          );
        } else {
          throw const FormatException('Invalid exercise metadata');
        }
      }
      return _ready = ExerciseRig._(Map.unmodifiable(clips));
    } catch (_) {
      sheet.dispose();
      rethrow;
    }
  }
}

class ExerciseClip {
  const ExerciseClip._(
    this.move,
    this.duration,
    this.poster,
    this._sheet,
    this._thumbnail,
    this._primary,
    this._alternate,
    this._frames,
  );

  final ExerciseMove move;
  final Duration duration;
  final double poster;
  final ui.Image _sheet;
  final Rect _thumbnail;
  final _Grid _primary, _alternate;
  final List<int> _frames;

  _Grid _view(bool alternate) => alternate ? _alternate : _primary;

  double aspectRatio(bool alternate) {
    final grid = _view(alternate);
    return grid.width / grid.height;
  }

  /// Each call gives the caller exclusive ownership of the decoded view.
  Future<ExerciseAtlas> loadAtlas(bool alternate, {AssetBundle? bundle}) async {
    final file = '${EnumName(move).name}-${alternate ? 1 : 0}.webp';
    final image = await _view(alternate).load(bundle ?? rootBundle, file);
    return ExerciseAtlas._(this, alternate, image);
  }
}

/// Dispose when superseded, including when a load completes after dismissal.
class ExerciseAtlas {
  ExerciseAtlas._(this._clip, this.alternate, this._image);
  final ExerciseClip _clip;
  final bool alternate;
  ui.Image? _image;

  /// Carry a single pose across the sheet transition, never a second atlas.
  ExerciseStill? still(double phase) {
    final image = _image;
    if (image == null) return null;
    final grid = _clip._view(alternate);
    final tick = (phase * _clip._frames.length).round() % _clip._frames.length;
    final tile = grid.tile(_clip._frames[tick]);
    final recorder = ui.PictureRecorder();
    Canvas(
      recorder,
    ).drawImageRect(image, tile, Offset.zero & tile.size, Paint());
    final picture = recorder.endRecording();
    try {
      return ExerciseStill._(
        _clip,
        alternate,
        picture.toImageSync(grid.width, grid.height),
      );
    } finally {
      picture.dispose();
    }
  }

  void dispose() {
    _image?.dispose();
    _image = null;
  }
}

class ExerciseStill {
  ExerciseStill._(this.clip, this.alternate, this._image);
  final ExerciseClip clip;
  final bool alternate;
  ui.Image? _image;
  void dispose() {
    _image?.dispose();
    _image = null;
  }
}

class _Grid {
  const _Grid(this.width, this.height, this.columns, this.count);
  final int width, height, columns, count;

  factory _Grid.read(Object? value) {
    if (value case [final int w, final int h, final int cols, final int n]
        when w > 0 &&
            h > 0 &&
            cols > 0 &&
            n > 0 &&
            w <= 4096 ~/ cols &&
            n <= (4096 ~/ h) * cols) {
      return _Grid(w, h, cols, n);
    }
    throw const FormatException('Invalid exercise frame grid');
  }

  Rect tile(int index) => Rect.fromLTWH(
    (index % columns * width).toDouble(),
    (index ~/ columns * height).toDouble(),
    width.toDouble(),
    height.toDouble(),
  );

  // Check dimensions before allocating the decoded pixels. Bypass the global
  // image cache so leaving the sheet can release the entire motion texture.
  Future<ui.Image> load(AssetBundle bundle, String file) async {
    final buffer = await bundle.loadBuffer('$_directory/$file');
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final rows = (count + columns - 1) ~/ columns;
      if (descriptor.width != columns * width ||
          descriptor.height != rows * height) {
        throw const FormatException('Mismatched exercise sheet dimensions');
      }
      codec = await descriptor.instantiateCodec();
      if (codec.frameCount != 1) {
        throw const FormatException('Expected a single exercise sheet');
      }
      return (await codec.getNextFrame()).image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }
}
