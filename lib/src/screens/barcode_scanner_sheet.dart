import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../l10n/l10n.dart';
import '../models/barcode.dart';
import '../models/logged_meal.dart';
import '../services/crash_reporter.dart';
import '../services/meal_camera_launcher.dart' show openAppSettingsForCamera;
import '../theme/app_tokens.dart';
import '../widgets/design/design.dart';
import '../widgets/kcal/meal_slot_picker.dart';

/// Barcode result with the destination chosen above the camera preview.
class BarcodeScan {
  const BarcodeScan({required this.code, required this.slot});

  final String code;
  final MealSlot slot;
}

/// Opens the barcode scanner as a ~60% bottom panel, same frame as the AI scan
/// camera ([MealCameraSheet]). Returns code + slot, or null on cancel.
///
/// [initialSlot] presets the meal context; the choice made in the scanner
/// wins.
Future<BarcodeScan?> showBarcodeScannerSheet(
  BuildContext context, {
  required MealSlot initialSlot,
}) {
  return showModalBottomSheet<BarcodeScan>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: context.t.scrim,
    builder: (_) => BarcodeScannerSheet(initialSlot: initialSlot),
  );
}

/// A typed code with the right length whose last digit is not its check
/// digit: almost always a typo, which would otherwise be looked up (or saved
/// as an own product) under a code no scan ever delivers.
bool _checkDigitMismatch(String digits) =>
    RegExp(r'^(\d{8}|\d{12}|\d{13})$').hasMatch(digits) &&
    !hasValidGtinCheckDigit(digits);

class BarcodeScannerSheet extends StatefulWidget {
  const BarcodeScannerSheet({super.key, required this.initialSlot});

  final MealSlot initialSlot;

  @override
  State<BarcodeScannerSheet> createState() => _BarcodeScannerSheetState();
}

class _BarcodeScannerSheetState extends State<BarcodeScannerSheet>
    with WidgetsBindingObserver {
  final MobileScannerController controller = MobileScannerController(
    // A hit behind the meal picker is ignored by the route guard. Let the
    // native scanner retry that same code once the picker closes.
    detectionSpeed: DetectionSpeed.normal,
    formats: const [BarcodeFormat.ean8, BarcodeFormat.ean13, BarcodeFormat.upcA],
    // autoZoom pulls the barcode in instead of leaving it small in the
    // wide-angle sensor image, which makes scanning far more reliable.
    autoZoom: true,
  );
  bool hasReturned = false;

  bool _analyzerHaengt = false;

  /// A code may be unreadable even with a working camera.
  bool _manuelleEingabe = false;
  Future<void>? _manualStop;

  /// Set when the user was sent to Settings: the next resume retries the
  /// camera even though the last start ended in `permissionDenied`.
  bool _settingsGeoeffnet = false;

  late MealSlot _slot;

  @override
  void initState() {
    super.initState();
    // [MobileScanner] only observes the lifecycle for its OWN controller; with
    // an injected one (ours) the preview froze after an app switch (F4-03).
    WidgetsBinding.instance.addObserver(this);
    _slot = widget.initialSlot;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (hasReturned || _manuelleEingabe) return;
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        unawaited(_analyzerStoppen());
      case AppLifecycleState.resumed:
        unawaited(_nachResumeStarten());
    }
  }

  /// Restart after an interruption. Permission guard as in mobile_scanner's
  /// own observer — except right after a Settings visit, which is the one
  /// moment a fresh start may succeed where the last one was denied.
  Future<void> _nachResumeStarten() async {
    final value = controller.value;
    if (value.isRunning || value.isStarting) return;
    final retryAfterSettings = _settingsGeoeffnet;
    _settingsGeoeffnet = false;
    if (!value.hasCameraPermission && !retryAfterSettings) return;
    try {
      await controller.start();
    } catch (_) {
      // `start()` reports permission errors via `value.error`; anything else
      // (already starting, disposed) leaves the current layer in place.
    }
  }

  /// Surfaces analysis errors instead of swallowing them.
  ///
  /// The FIRST error counts. A blurry frame produces no error at all (it takes
  /// the success path with an empty barcode list); `onDetectError` only fires
  /// on an ML Kit processing error, and that branch never calls
  /// `imageProxy.close()`. With STRATEGY_KEEP_ONLY_LATEST CameraX then
  /// delivers no further frame, so any threshold > 1 is unreachable.
  ///
  /// The restart is required because the analyzer cannot recover on its own —
  /// otherwise the preview stays live while the scanner is dead.
  void handleDetectError(Object error, StackTrace stackTrace) {
    if (hasReturned || !mounted || _analyzerHaengt || _manuelleEingabe) return;
    setState(() => _analyzerHaengt = true);
    CrashReporter.capture(error, stackTrace, context: 'barcode-detect');
  }

  /// Stops the analyzer and marks this sheet as done.
  ///
  /// Must run before EVERY pop: the close animation takes ~250 ms and the
  /// [MobileScanner] is only torn down at its end, so a late hit would pop a
  /// second time and take the underlying sheet with it.
  ///
  /// `controller.stop()` cuts the barcode subscription synchronously; only the
  /// platform stop behind it is async, so it is fired and not awaited.
  void _erkennungBeenden() {
    if (hasReturned) return;
    hasReturned = true;
    unawaited(_analyzerStoppen());
  }

  Future<void> _analyzerStoppen() async {
    try {
      await controller.stop();
    } catch (_) {
      // The sheet is on its way out and `dispose()` cleans up anyway, so a
      // failed stop has no consequence here.
    }
  }

  void _selectSlot(MealSlot slot) {
    if (slot == _slot) return;
    HapticFeedback.selectionClick();
    setState(() => _slot = slot);
  }

  void _schliessen() {
    _erkennungBeenden();
    Navigator.of(context).pop();
  }

  Future<void> _neuStarten() async {
    setState(() {
      _analyzerHaengt = false;
    });
    try {
      await controller.stop();
      if (!mounted || hasReturned || _manuelleEingabe) return;
      await controller.start();
    } catch (_) {
      // If the restart fails, keep the notice up — a silent failure would be
      // exactly the previous bug.
      if (mounted) setState(() => _analyzerHaengt = true);
    }
  }

  void _einstellungenOeffnen() {
    _settingsGeoeffnet = true;
    unawaited(openAppSettingsForCamera());
  }

  void _manuellEingeben() {
    if (hasReturned || _manuelleEingabe) return;
    setState(() => _manuelleEingabe = true);
    // Keep the scanner widget attached, but release the camera and torch.
    if (controller.value.isRunning) _manualStop = _analyzerStoppen();
  }

  Future<void> _manuelleEingabeSchliessen() async {
    final stop = _manualStop;
    if (stop != null) await stop;
    if (!mounted || hasReturned || !_manuelleEingabe) return;
    setState(() {
      _manuelleEingabe = false;
      _manualStop = null;
      _analyzerHaengt = false;
    });
    // Cancelling a fallback after permission denial must not prompt again.
    if (stop != null) await _nachResumeStarten();
  }

  /// Typed code takes the same exit as a scanned one, so the caller's
  /// `lookupBarcode` path stays the single consumer.
  void _codeAbgeben(String code) {
    if (hasReturned || !mounted) return;
    _erkennungBeenden();
    Navigator.of(context).pop(BarcodeScan(code: code, slot: _slot));
  }

  void handleDetect(BarcodeCapture capture) {
    // The manual form shares this route, so the route guard alone cannot
    // stop a late detection from replacing the typed barcode.
    if (hasReturned || !mounted || _manuelleEingabe) {
      return;
    }
    // Second guard against the same double pop: `hasReturned` only covers
    // what goes through this class. If the route is no longer topmost, a pop
    // here would hit the route below.
    if (ModalRoute.of(context)?.isCurrent != true) {
      return;
    }

    // A good frame means the analyzer is running again.
    if (_analyzerHaengt) setState(() => _analyzerHaengt = false);

    for (final barcode in capture.barcodes) {
      final rawValue = barcode.rawValue;
      if (rawValue != null && rawValue.trim().isNotEmpty) {
        // GTIN-13 for UPC-A on both platforms (FOOD-6). The native decoder
        // has verified the check digit; a code that does not normalize is
        // handed on as read rather than dropped.
        final code = normalizeBarcode(rawValue) ?? rawValue.trim();
        _codeAbgeben(code);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    // Size the panel first, then lift only the form above its keyboard.
    // The preview needs its full height while the keyboard slides away.
    final availableHeight = sheetMaxHeight(
      MediaQueryData.fromView(View.of(context)).copyWith(
        viewInsets: EdgeInsets.zero,
      ),
    );
    final expandPanel =
        _manuelleEingabe ||
        mediaQuery.textScaler.scale(14) > 18 ||
        mediaQuery.size.height < 600;
    final panelHeight = expandPanel
        ? availableHeight
        : (mediaQuery.size.height * 0.6).clamp(0.0, availableHeight);
    final picker = MealSlotPicker(
      selected: _slot,
      onSelected: _selectSlot,
      keyPrefix: 'barcode-slot-',
    );

    return PopScope<Object?>(
      // Listener only, no veto: `canPop` stays true. Swipe, barrier tap and
      // system back bypass [_schliessen], so this is how the sheet learns of
      // them and can stop the analyzer before the fade-out.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _erkennungBeenden();
      },
      child: SizedBox(
        height: panelHeight,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: _manuelleEingabe ? mediaQuery.viewInsets.bottom : 0,
          ),
          child: Container(
            // The page ground plus the 1 px edge of every Eatova sheet.
            decoration: BoxDecoration(
              color: context.t.bg,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(rSheet),
              ),
            ),
            foregroundDecoration: sheetEdgeDecoration(context.t),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                const SheetHandle(
                  padding: EdgeInsets.only(top: 10, bottom: 4),
                ),
                if (!_manuelleEingabe) ...[
                  _HeaderRow(onClose: _schliessen),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: picker,
                  ),
                ],
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        _manuelleEingabe ? 0 : rCard,
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          MobileScanner(
                            controller: controller,
                            onDetect: handleDetect,
                            // Without this handler the default is literally
                            // "do nothing", so analysis errors vanished:
                            // `errorBuilder` hangs off
                            // `controller.value.error`, which they never set.
                            // Worse, the error path never closes the
                            // imageProxy, so under
                            // STRATEGY_KEEP_ONLY_LATEST the analyzer stalls
                            // after the FIRST bad frame — live preview, scan
                            // frame, never a hit and never a message.
                            onDetectError: handleDetectError,
                            // Fills the frame without distortion (crops
                            // instead of squashing), like the AI scan preview.
                            fit: BoxFit.cover,
                            placeholderBuilder: (_) =>
                                const _ScannerLoadingLayer(),
                            errorBuilder: (_, error) {
                              if (_manuelleEingabe) {
                                return const SizedBox.shrink();
                              }
                              return _ScannerFailedLayer(
                                permissionDenied:
                                    error.errorCode ==
                                    MobileScannerErrorCode.permissionDenied,
                                onOpenSettings: _einstellungenOeffnen,
                                onTypeBarcode: _manuellEingeben,
                              );
                            },
                          ),
                          // Overlays only while the camera is not in an error
                          // state, or frame and hint would sit on top of the
                          // error message.
                          ValueListenableBuilder<MobileScannerState>(
                            valueListenable: controller,
                            builder: (context, state, child) =>
                                state.isRunning &&
                                    !_analyzerHaengt &&
                                    !_manuelleEingabe
                                ? child!
                                : const SizedBox.shrink(),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                const _EdgeScrim(),
                                Column(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Center(
                                        child: Container(
                                          key: const ValueKey(
                                            'barcode-scanner-hint',
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 7,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withValues(
                                              alpha: 0.42,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              rPill,
                                            ),
                                            border: Border.all(
                                              color: Colors.white.withValues(
                                                alpha: 0.35,
                                              ),
                                            ),
                                          ),
                                          child: Text(
                                            context.l10n.foodBarcodeHintText,
                                            // The type scale; white because
                                            // it sits on the camera image.
                                            style: AppType.ui(
                                              11.5,
                                              weight: FontWeight.w700,
                                              color: context.t.onImage,
                                              letterSpacing: -0.1,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const Expanded(
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 8,
                                        ),
                                        child: Center(child: _ScanFrame()),
                                      ),
                                    ),
                                    const SizedBox(height: 72),
                                  ],
                                ),
                                Positioned(
                                  bottom: 14,
                                  left: 0,
                                  right: 0,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    spacing: 16,
                                    children: [
                                      AppIconButton(
                                        key: const ValueKey('barcode-type-in'),
                                        icon: AppIcons.keyboardAlt,
                                        semanticLabel:
                                            context.l10n.foodBarcodeTypeInButton,
                                        target: 48,
                                        onTap: _manuellEingeben,
                                      ),
                                      _TorchButton(controller: controller),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_analyzerHaengt && !_manuelleEingabe)
                            _AnalyzerStalledLayer(
                              onRetry: _neuStarten,
                              onTypeBarcode: _manuellEingeben,
                            ),
                          if (_manuelleEingabe)
                            _ManualBarcodeLayer(
                              picker: picker,
                              onClose: _schliessen,
                              onSubmit: _codeAbgeben,
                              onBack: _manuelleEingabeSchliessen,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(height: mediaQuery.padding.bottom + 6),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Target frame in barcode proportions; lime is the food-tab accent (cyan was
/// a macro data colour and off-palette).
class _ScanFrame extends StatelessWidget {
  const _ScanFrame();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('barcode-scan-frame'),
      width: 220,
      height: 132,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(rCard),
        // The frame sits ON the camera image: `lime` carries in both modes,
        // `accent` would be dark green on a dark image in light mode.
        border: Border.all(
          color: context.t.imageAccent.withValues(alpha: 0.9),
          width: 2,
        ),
      ),
    );
  }
}

class _TorchButton extends StatelessWidget {
  const _TorchButton({required this.controller});

  final MobileScannerController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MobileScannerState>(
      valueListenable: controller,
      builder: (context, state, _) {
        if (state.torchState == TorchState.unavailable) {
          return const SizedBox.shrink();
        }
        final on = state.torchState == TorchState.on;
        // Icon-only: the screen reader needs its name and on/off state.
        return Semantics(
          button: true,
          toggled: on,
          label: context.l10n.foodTorchLabel,
          child: Material(
            key: const ValueKey('barcode-torch'),
            color: on
                ? context.t.imageAccent.withValues(alpha: 0.92)
                : Colors.black.withValues(alpha: 0.45),
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: controller.toggleTorch,
              // A press brightens the glass a step: no ripple, still a state.
              highlightColor: context.t.onImage.withValues(alpha: 0.16),
              child: SizedBox(
                width: 48,
                height: 48,
                child: Icon(
                  on ? AppIcons.flashOn : AppIcons.flashOff,
                  // The lit torch keeps black on the fixed image accent.
                  color: on ? Colors.black : context.t.onImage,
                  size: AppIconSize.standard,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ScannerLoadingLayer extends StatelessWidget {
  const _ScannerLoadingLayer();

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return ColoredBox(
      color: t.bg,
      child: const Center(child: AppSpinner()),
    );
  }
}

/// Camera dead or permission denied (F4-04). Both offer typing the code;
/// only the permission case sends to Settings, where the fix actually is.
class _ScannerFailedLayer extends StatelessWidget {
  const _ScannerFailedLayer({
    required this.permissionDenied,
    required this.onOpenSettings,
    required this.onTypeBarcode,
  });

  final bool permissionDenied;
  final VoidCallback onOpenSettings;
  final VoidCallback onTypeBarcode;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    return ColoredBox(
      key: const ValueKey('barcode-scanner-failed'),
      color: t.bg,
      child: Center(
        // Scrolls instead of overflowing on a short preview or at 2x text.
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          // The app's calm state (glyph tile, guidance, soft pills), as in
          // the add sheet's search.
          child: CalmState(
            icon: AppIcons.noPhotography,
            text: permissionDenied
                ? l10n.foodBarcodePermissionDeniedMessage
                : l10n.foodCameraUnavailableMessage,
            // Design-system pills on the sheet's `bg` (F8-10: no colour
            // copies). Typing is the only way out when the camera is dead,
            // so it takes the accent unless Settings is the real fix.
            actions: [
              if (permissionDenied)
                SoftPillButton(
                  key: const ValueKey('barcode-open-settings'),
                  onTap: onOpenSettings,
                  icon: AppIcons.settings,
                  label: l10n.foodOpenSettingsButton,
                ),
              SoftPillButton(
                key: const ValueKey('barcode-type-in'),
                onTap: onTypeBarcode,
                icon: AppIcons.keyboardAlt,
                label: l10n.foodBarcodeTypeInButton,
                tone: permissionDenied
                    ? SoftPillTone.neutral
                    : SoftPillTone.accent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The title and meal picker scroll with the form. At large type they can
/// otherwise consume the entire viewport above the keyboard.
class _ManualBarcodeLayer extends StatefulWidget {
  const _ManualBarcodeLayer({
    required this.picker,
    required this.onClose,
    required this.onSubmit,
    required this.onBack,
  });

  final Widget picker;
  final VoidCallback onClose;
  final ValueChanged<String> onSubmit;
  final VoidCallback onBack;

  @override
  State<_ManualBarcodeLayer> createState() => _ManualBarcodeLayerState();
}

class _ManualBarcodeLayerState extends State<_ManualBarcodeLayer> {
  final TextEditingController _controller = TextEditingController();
  bool _invalid = false;

  /// The length fits, only the check digit does not: named apart, since
  /// "8, 12 or 13 digits" would not tell the user what is wrong.
  bool _checkDigitWrong = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final digits = _controller.text.trim();
    // Same canonical form as a scan (FOOD-6): UPC-A goes out as GTIN-13.
    final code = normalizeBarcode(digits);
    if (code == null) {
      setState(() {
        _invalid = true;
        _checkDigitWrong = _checkDigitMismatch(digits);
      });
      return;
    }
    widget.onSubmit(code);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    return ColoredBox(
      key: const ValueKey('barcode-manual-layer'),
      color: t.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SheetHeader(
              title: l10n.foodBarcodeTypeInButton,
              compact: true,
              onClose: widget.onClose,
              closeKey: const ValueKey('barcode-close-button'),
              closeTooltip: l10n.commonClose,
              padding: const EdgeInsets.symmetric(vertical: 2),
            ),
            widget.picker,
            const SizedBox(height: 16),
            Text(
              l10n.foodBarcodeManualLabel.toUpperCase(),
              semanticsLabel: l10n.foodBarcodeManualLabel,
              style: AppType.sectionEyebrow(t.ink2),
            ),
            const SizedBox(height: kSpace8),
            // Capsule, fill states (rest/focus/error) and the error line come
            // from inputDecorationTheme — no decoration copy here.
            TextField(
              key: const ValueKey('barcode-manual-field'),
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [
                // Preserve invalid characters and excess digits for validation.
                // A pasted code can have a valid but unrelated 13-digit prefix.
                FilteringTextInputFormatter.deny(RegExp(r'\s+')),
              ],
              onChanged: (_) {
                if (_invalid) setState(() => _invalid = false);
              },
              onSubmitted: (_) => _submit(),
              style: AppType.ui(15, weight: FontWeight.w600, color: t.ink),
              decoration: InputDecoration(
                hintText: l10n.foodBarcodeManualHint,
                errorMaxLines: 5,
                errorText: !_invalid
                    ? null
                    : _checkDigitWrong
                    ? l10n.foodOwnProductCheckDigitInvalid
                    : l10n.foodBarcodeManualInvalid,
              ),
            ),
            const SizedBox(height: 14),
            // The standard foot action of a sheet form.
            PrimaryActionButton(
              key: const ValueKey('barcode-manual-submit'),
              label: l10n.foodBarcodeManualSubmit,
              icon: AppIcons.search,
              onTap: _submit,
            ),
            const SizedBox(height: 10),
            SoftPillButton(
              key: const ValueKey('barcode-manual-back'),
              onTap: widget.onBack,
              label: l10n.commonCancel,
              tone: SoftPillTone.quiet,
              size: SoftPillSize.regular,
              expand: true,
            ),
          ],
        ),
      ),
    );
  }
}

/// Soft dark gradients top and bottom so hint pill and torch stay readable on
/// bright camera images (same as MealCameraSheet).
///
/// The literal `Colors.black`/`Colors.white` here are NOT forgotten tokens:
/// they sit on a live camera image, not a theme surface. A token-coloured
/// scrim would become a light veil on a light image and destroy readability.
class _EdgeScrim extends StatelessWidget {
  const _EdgeScrim();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.4),
              Colors.transparent,
              Colors.transparent,
              Colors.black.withValues(alpha: 0.5),
            ],
            stops: const [0.0, 0.2, 0.68, 1.0],
          ),
        ),
      ),
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Compact title: the height belongs to the viewfinder.
    return SheetHeader(
      title: l10n.foodScanBarcodeTooltip,
      compact: true,
      onClose: onClose,
      closeKey: const ValueKey('barcode-close-button'),
      closeTooltip: l10n.commonClose,
      padding: const EdgeInsets.fromLTRB(20, 2, 18, 2),
    );
  }
}

/// The analyzer stopped delivering frames — shown, not swallowed.
///
/// Not `_ScannerFailedLayer`: that describes dead camera access with no way
/// out. Here the camera is fine, only detection stalled, and a restart helps.
/// Cover the live image while the user is reading the recovery actions.
class _AnalyzerStalledLayer extends StatelessWidget {
  const _AnalyzerStalledLayer({
    required this.onRetry,
    required this.onTypeBarcode,
  });

  final VoidCallback onRetry;
  final VoidCallback onTypeBarcode;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    return Container(
      key: const ValueKey('barcode-analyzer-stalled'),
      color: t.bg,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.refresh, size: AppIconSize.large, color: t.ink),
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  l10n.foodDetectionStalledTitle,
                  textAlign: TextAlign.center,
                  style: AppType.ui(
                    15,
                    weight: FontWeight.w800,
                    color: t.ink,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.foodDetectionStalledBody,
                textAlign: TextAlign.center,
                style: AppType.ui(
                  12,
                  color: t.ink2,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 14),
              PrimaryActionButton(
                key: const ValueKey('barcode-analyzer-restart'),
                onTap: onRetry,
                label: l10n.foodRestartScannerButton,
                height: kButtonMinHeight,
              ),
              const SizedBox(height: 10),
              SoftPillButton(
                key: const ValueKey('barcode-type-in'),
                label: l10n.foodBarcodeTypeInButton,
                icon: AppIcons.keyboardAlt,
                onTap: onTypeBarcode,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
