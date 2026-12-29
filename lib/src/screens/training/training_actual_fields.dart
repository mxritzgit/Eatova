import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../models/number_input.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/common/decimal_text.dart';
import '../../widgets/design/design.dart';

/// Reuse the editor's draft and validation for the player's +/- controls.
typedef TrainingStepperBuilder =
    Widget Function(
      Widget field,
      bool focused,
      bool valid,
      VoidCallback? decrease,
      VoidCallback? increase,
    );

/// One compact number cell of a player set row (spec A3): borderless soft
/// fill, focus = fill change, Done closes the keyboard. Shows [value] unless
/// the user is typing; reports only valid values. Weight ([decimal]) may be
/// blank, repetitions may not.
class TrainingSetValueField extends StatefulWidget {
  const TrainingSetValueField({
    super.key,
    required this.value,
    required this.decimal,
    required this.semanticLabel,
    required this.onChanged,
    required this.onValidityChanged,
    this.fieldKey,
    this.enabled = true,
    this.muted = false,
    this.replaceRevision,
    this.stepperBuilder,
  });

  final num? value;
  final bool decimal;
  final String semanticLabel;
  final ValueChanged<num?> onChanged;

  /// Called when validity flips, and with true when an invalid field
  /// unmounts. That last call comes from dispose, while the tree is locked:
  /// the caller must defer any rebuild.
  final ValueChanged<bool> onValidityChanged;
  final Key? fieldKey;
  final TrainingStepperBuilder? stepperBuilder;
  final bool enabled;

  /// Prefilled, not yet confirmed by the set's ✓.
  final bool muted;

  /// An explicit replace (Copy last time): a new non-null revision adopts
  /// [value] even over invalid text, which is otherwise kept until fixed.
  final int? replaceRevision;

  @override
  State<TrainingSetValueField> createState() => _TrainingSetValueFieldState();
}

class _TrainingSetValueFieldState extends State<TrainingSetValueField> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _filled = false;
  bool _valid = true;

  num? get _parsed {
    final input = NumberInput.parse(_text.text);
    return widget.decimal ? input.value : input.wholeValue;
  }

  int get _limit => widget.decimal ? 2000 : 1000;

  bool get _isValid {
    if (widget.decimal && _text.text.trim().isEmpty) return true;
    final value = _parsed;
    return value != null && value >= 0 && value <= _limit;
  }

  String _format(num? value) => value == null
      ? ''
      : widget.decimal
      ? formatTrainingWeightInput(value.toDouble(), context.l10n)
      : '${value.toInt()}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // "62,5" under de: the text needs the locale, unreadable in initState.
    if (!_filled) _text.text = _format(widget.value);
    _filled = true;
  }

  @override
  void didUpdateWidget(TrainingSetValueField old) {
    super.didUpdateWidget(old);
    // A carried prefill, an undo or a copied Last time replaces the text,
    // but never under the user's fingers.
    final replace =
        old.replaceRevision != null &&
        widget.replaceRevision != null &&
        widget.replaceRevision != old.replaceRevision;
    if (_focus.hasFocus) return;
    if (replace || (_valid && widget.value != _parsed)) {
      _text.text = _format(widget.value);
    }
    if (replace && !_valid) {
      _valid = true;
      widget.onValidityChanged(true);
    }
  }

  void _changed(String _) {
    final valid = _isValid;
    if (valid != _valid) {
      setState(() => _valid = valid);
      widget.onValidityChanged(valid);
    }
    if (valid) widget.onChanged(_text.text.trim().isEmpty ? null : _parsed);
  }

  void _step(int direction) {
    if (!widget.enabled || !_isValid) return;
    final delta = direction * (widget.decimal ? .5 : 1);
    final next = ((_parsed ?? 0) + delta).clamp(0, _limit);
    final text = _format(next);
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _changed(text);
  }

  @override
  void dispose() {
    // Invalid text never reached the caller and goes with the field, so its
    // report must not outlive it.
    if (!_valid) widget.onValidityChanged(true);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final builder = widget.stepperBuilder;
    if (builder != null) {
      return ListenableBuilder(
        listenable: Listenable.merge([_text, _focus]),
        builder: (context, _) {
          final current = _parsed ?? 0;
          final enabled = _valid && widget.enabled;
          return builder(
            LayoutBuilder(
              builder: (context, box) {
                final style = DefaultTextStyle.of(context).style;
                final base = style.fontSize ?? 28;
                // Fit the unrounded decimal. Long drafts remain scrollable.
                final text = TextPainter(
                  text: TextSpan(text: _text.text, style: style),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  maxLines: 1,
                )..layout();
                final size = base * (box.maxWidth - 4) / (text.width + .01);
                text.dispose();
                return _input(
                  context,
                  style.copyWith(fontSize: size.clamp(11.0, base)),
                );
              },
            ),
            _focus.hasFocus,
            _valid,
            enabled && current > 0 ? () => _step(-1) : null,
            enabled && current < _limit ? () => _step(1) : null,
          );
        },
      );
    }
    final t = context.t;
    return FieldCapsule(
      focusNode: _focus,
      error: !_valid,
      enabled: widget.enabled,
      shadow: false,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      constraints: const BoxConstraints(minHeight: 48),
      alignment: Alignment.center,
      child: _input(
        context,
        AppType.ui(
          15,
          weight: FontWeight.w700,
          color: widget.muted ? t.ink2 : t.ink,
        ),
      ),
    );
  }

  Widget _input(BuildContext context, TextStyle style) {
    final t = context.t;
    final stepper = widget.stepperBuilder != null;
    return Semantics(
      label: widget.semanticLabel,
      child: TextField(
        key: widget.fieldKey,
        controller: _text,
        focusNode: _focus,
        enabled: widget.enabled,
        textAlign: TextAlign.center,
        keyboardType: TextInputType.numberWithOptions(decimal: widget.decimal),
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _focus.unfocus(),
        onChanged: _changed,
        cursorColor: t.accent,
        style: style,
        decoration: InputDecoration(
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          errorBorder: InputBorder.none,
          focusedErrorBorder: InputBorder.none,
          filled: false,
          isDense: true,
          constraints: stepper ? const BoxConstraints(minHeight: 48) : null,
          contentPadding: EdgeInsets.symmetric(vertical: stepper ? 5 : 13),
          hintText: widget.decimal ? '–' : null,
          hintStyle: AppType.ui(15, color: t.ink3),
        ),
      ),
    );
  }
}

/// A set's weight for labels: "62,5" under de, "60" not "60.0".
String formatTrainingWeight(double kg, AppLocalizations l10n) =>
    formatDecimal(kg, l10n);

/// Keep all six input digits for editable prefills. A rounded label would
/// count as an edit and propagate to later sets. "62.1250" avoids ambiguity.
String formatTrainingWeightInput(double kg, AppLocalizations l10n) =>
    formatDecimalInput(kg, l10n, maxFractionDigits: 6);
