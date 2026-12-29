import 'dart:async';
import 'dart:developer' as dev;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../l10n/l10n.dart';
import '../models/logged_meal.dart';
import '../models/meal_analysis_request.dart';
import '../services/meal_camera_launcher.dart';
import '../services/meal_photo_compressor.dart';
import '../services/meal_photo_temp_file.dart';
import '../theme/app_theme.dart';
import '../theme/app_tokens.dart';
import '../widgets/common/app_snack.dart';
import '../widgets/design/design.dart';
import '../widgets/kcal/meal_slot_picker.dart';

/// In-app camera as an animated bottom panel. Pops a [MealCameraCapture], or
/// null on cancel. Swappable via [MealCameraLauncher] for widget tests.
class MealCameraSheet extends StatefulWidget {
  const MealCameraSheet({super.key, required this.initialSlot});

  final MealSlot initialSlot;

  @override
  State<MealCameraSheet> createState() => _MealCameraSheetState();
}

/// Why the preview is not running. Permission gets its own state because the
/// way out differs: Settings, not "try again".
enum _CameraFailure { unavailable, permissionDenied }

/// `CameraException.code` values of camera_android_camerax and
/// camera_avfoundation for a denied/restricted permission.
const Set<String> _permissionErrorCodes = <String>{
  'CameraAccessDenied',
  'CameraAccessDeniedWithoutPrompt',
  'CameraAccessRestricted',
};

/// The viewfinder's theme: the dark palette in either display mode.
final ThemeData _viewfinderTheme = buildEatovaTheme(Brightness.dark);

class _MealCameraSheetState extends State<MealCameraSheet>
    with WidgetsBindingObserver {
  CameraController? _controller;
  late MealSlot _slot;
  bool _busy = false;
  _CameraFailure? _failure;
  bool _torchOn = false;

  /// Set once the device refuses the torch (no flash unit); hides the button.
  bool _torchUnavailable = false;

  /// Serialises camera setup/teardown: lifecycle events outrun `initialize()`,
  /// so two controllers could coexist or a pause be lost.
  Future<void> _cameraQueue = Future<void>.value();

  void _enqueueCameraOp(Future<void> Function() op) {
    _cameraQueue = _cameraQueue
        .then((_) => op())
        // A failed setup/teardown must not break the chain for the next resume.
        .catchError((Object _) {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _slot = widget.initialSlot;
    _enqueueCameraOp(_initCamera);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final controller = _controller;
    // Detach before releasing so a pending queue op cannot find it.
    _controller = null;
    controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // No `_controller == null` guard (Review D3): the pause branch nulls that
    // very field, making the resumed branch unreachable.
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _enqueueCameraOp(_teardownCamera);
      case AppLifecycleState.resumed:
        _enqueueCameraOp(_initCamera);
    }
  }

  /// Releases the camera. The field is nulled in `setState` BEFORE `dispose()`,
  /// or `build` keeps rendering a dead controller's texture.
  Future<void> _teardownCamera() async {
    final controller = _controller;
    if (controller == null) return;
    if (mounted) {
      setState(() {
        _controller = null;
        // The next controller starts with its torch off.
        _torchOn = false;
      });
    } else {
      _controller = null;
    }
    try {
      await controller.dispose();
    } catch (_) {
      // An already dead controller is not a UI error.
    }
  }

  Future<void> _initCamera() async {
    if (!mounted) return;
    // A second `initialize()` would leak the already running controller.
    if (_controller != null) return;

    CameraController? controller;
    try {
      final cameras = await availableCameras();
      if (!mounted) return;
      if (cameras.isEmpty) {
        setState(() => _failure = _CameraFailure.unavailable);
        return;
      }
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      // veryHigh (1080p): sharp enough to analyse, under the 5 MB limit.
      controller = CameraController(
        back,
        ResolutionPreset.veryHigh,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await controller.initialize();
      // Sheet closed meanwhile: don't leave the fresh controller behind.
      if (!mounted) {
        await controller.dispose();
        return;
      }
      // iOS only: it otherwise rotates preview and photo buffers on physical
      // turns, despite the portrait lock. On Android the lock pins CameraX's
      // target rotation, so a tablet that ignores the portrait request
      // (Android 16, sw >= 600) would take sideways photos; there the
      // rotation follows the UI instead.
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        // AVFoundation defaults to auto on cameras with a flash. Match the
        // unlit control before the first shot and after every resume.
        try {
          await controller.setFlashMode(FlashMode.off);
        } on CameraException {
          // A camera without a flash can still take pictures.
        }
        try {
          await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
        } on CameraException {
          // Without the lock the camera still runs; not a failure.
        }
      }
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _torchUnavailable = false;
        _failure = null;
      });
    } catch (error) {
      // Permission revoked, no camera, plugin error: show the error layer.
      final partial = controller;
      if (partial != null && !identical(_controller, partial)) {
        try {
          await partial.dispose();
        } catch (_) {
          // A controller that never finished setup has nothing to release.
        }
      }
      if (mounted) setState(() => _failure = _classifyFailure(error));
    }
  }

  static _CameraFailure _classifyFailure(Object error) {
    if (error is CameraException && _permissionErrorCodes.contains(error.code)) {
      return _CameraFailure.permissionDenied;
    }
    return _CameraFailure.unavailable;
  }

  /// After Settings the OS resumes the app; the lifecycle observer then
  /// re-initialises the camera, so no explicit retry is needed here.
  void _openSettings() => unawaited(openAppSettingsForCamera());

  /// Only exit for image bytes from this sheet — camera **and** gallery.
  /// [compressMealPhoto] shrinks (base64 adds 33 %, server caps at 5 MB) and
  /// wipes EXIF (Review C4).
  Future<Uint8List> _compress(Uint8List raw) async {
    Uint8List bytes;
    try {
      bytes = await compute(compressMealPhoto, raw);
    } catch (_) {
      bytes = compressMealPhoto(raw);
    }
    dev.log(
      'meal photo compressed: ${raw.lengthInBytes} -> ${bytes.lengthInBytes} bytes',
      name: 'meal_camera',
    );
    return bytes;
  }

  Future<void> _toggleTorch() async {
    final controller = _controller;
    if (_busy || controller == null || !controller.value.isInitialized) return;
    final on = !_torchOn;
    try {
      // Off means `off`, not the platform default: iOS starts on `auto`, and
      // a flash that fires on its own glares on a plate.
      await controller.setFlashMode(on ? FlashMode.torch : FlashMode.off);
    } catch (_) {
      if (mounted && identical(_controller, controller)) {
        setState(() => _torchUnavailable = true);
      }
      return;
    }
    if (mounted && identical(_controller, controller)) {
      setState(() => _torchOn = on);
    }
  }

  void _selectSlot(MealSlot slot) {
    if (_busy || slot == _slot) return;
    HapticFeedback.selectionClick();
    setState(() => _slot = slot);
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (_busy || controller == null || !controller.value.isInitialized) return;
    setState(() => _busy = true);
    // Outside the try so the finally always clears the cached shot.
    XFile? shot;
    try {
      HapticFeedback.mediumImpact();
      shot = await controller.takePicture();
      final raw = await shot.readAsBytes();
      // Shrink the raw camera JPEG (1600 px long edge, q85), strip metadata.
      final bytes = await _compress(raw);
      if (!mounted) return;
      _returnCapture(path: shot.path, bytes: bytes);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _showError(context.l10n.foodPhotoCaptureFailedMessage);
    } finally {
      // Without [deleteMealPhotoTempFile] meal photos outlive account deletion.
      final temp = shot;
      if (temp != null) await deleteMealPhotoTempFile(temp.path);
    }
  }

  Future<void> _pickFromGallery() async {
    if (_busy) return;
    setState(() => _busy = true);
    // As in [_capture]: the picker copy's path must reach the finally block.
    XFile? picked;
    try {
      final image = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
        maxWidth: 1600,
      );
      if (image == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      picked = image;
      final raw = await image.readAsBytes();
      // Review C4: `image_picker` copies EXIF back via copyExif(), GPS
      // included — so the scrub is mandatory here too.
      final bytes = await _compress(raw);
      if (!mounted) return;
      _returnCapture(path: image.path, bytes: bytes);
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _showError(switch (error.code) {
        'photo_access_denied' ||
        'photo_access_restricted' => context.l10n.foodGalleryPermissionError,
        _ => context.l10n.foodImageLoadFailedMessage,
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _showError(context.l10n.foodImageLoadFailedMessage);
    } finally {
      // Only image_picker's cache copy is deleted; the original stays.
      final temp = picked;
      if (temp != null) await deleteMealPhotoTempFile(temp.path);
    }
  }

  /// `imageId` is a mere label: the upload rides on [bytes], and the file
  /// behind the path is already gone.
  void _returnCapture({required String path, required Uint8List bytes}) {
    if (!mounted) return;
    // The panel stays mounted through its reverse animation. A late photo
    // must not pop the entry sheet underneath it or another open route.
    if (ModalRoute.of(context)?.isCurrent != true) {
      setState(() => _busy = false);
      return;
    }
    Navigator.of(context).pop(
      MealCameraCapture(
        request: MealAnalysisRequest(
          imageId: path,
          imageBytes: bytes,
          // Lets the result sheet abort the upload when it is swiped away.
          cancellation: MealAnalysisCancellation(),
        ),
        previewBytes: bytes,
        slot: _slot,
      ),
    );
  }

  /// App toast (routes above a sheet host, auto-dismisses under reduced
  /// motion) instead of a raw Material snackbar.
  void _showError(String message) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    showAppSnack(
      context,
      message,
      icon: AppIcons.error,
      tone: SnackTone.error,
      duration: kSnackError,
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final largeText = mediaQuery.textScaler.scale(17) > 25.5;
    final panelHeight = sheetMaxHeightOf(context) * (largeText ? 1 : .85);
    final controller = _controller;
    final ready = controller != null && controller.value.isInitialized;

    final body = Column(
      children: [
        const SheetHandle(padding: EdgeInsets.only(top: 10, bottom: 4)),
        _HeaderRow(onClose: () => Navigator.of(context).pop()),
        Padding(
          // The sheets' 20 px gutter, like title and close ring.
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: IgnorePointer(
            ignoring: _busy,
            child: MealSlotPicker(
              selected: _slot,
              onSelected: _selectSlot,
              keyPrefix: 'meal-camera-slot-',
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(rCard),
              // The viewfinder is dark in both modes, like the barcode
              // scanner's: the capture chrome is white for the camera image,
              // so the loading and denied states share that dark ground
              // (on the light sheet a white shutter would vanish).
              child: Theme(
                data: _viewfinderTheme,
                child: ColoredBox(
                  color: AppTokens.dark.bg,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (ready)
                        _CoveredCameraPreview(controller: controller)
                      else if (_failure != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 104),
                          child: _CameraFailedLayer(
                            failure: _failure!,
                            onOpenSettings: _openSettings,
                          ),
                        )
                      else
                        const _CameraLoadingLayer(),
                      if (ready) ...[
                        const _EdgeScrim(),
                        const _ViewfinderGuide(),
                      ],
                      Positioned(
                        bottom: 14,
                        left: 20,
                        right: 20,
                        child: _CaptureBar(
                          canCapture: ready && !_busy,
                          busy: _busy,
                          onCapture: _capture,
                          onGallery: _pickFromGallery,
                          torchOn: _torchOn,
                          onTorch: ready && !_torchUnavailable
                              ? _toggleTorch
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: mediaQuery.viewPadding.bottom + 6),
      ],
    );
    // SnackHost INSIDE the ground color (review I-2): capture and gallery
    // errors keep the sheet open, so [_showError] must land above the modal
    // scrim, in the strip the host reserves below the preview.
    return Padding(
      padding: EdgeInsets.only(bottom: mediaQuery.viewInsets.bottom),
      child: SizedBox(
        height: panelHeight,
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
          child: SnackHost(
            measureToast: true,
            // A multiline error can leave less space than the fixed header
            // and controls. Keep the shutter above it and the title reachable.
            child: SingleChildScrollView(
              reverse: true,
              primary: false,
              child: SizedBox(height: panelHeight, child: body),
            ),
          ),
        ),
      ),
    );
  }
}

/// Cover fit without distortion: [CameraPreview] carries its own aspect ratio,
/// so it gets a [SizedBox] with that ratio, scaled to fill.
class _CoveredCameraPreview extends StatelessWidget {
  const _CoveredCameraPreview({required this.controller});

  final CameraController controller;

  /// The orientation [CameraPreview] sizes itself for (camera 0.12; no video
  /// here). Portrait on phones; landscape where the UI rotates with it.
  static bool _isLandscape(CameraValue value) {
    final orientation =
        value.previewPauseOrientation ??
        value.lockedCaptureOrientation ??
        value.deviceOrientation;
    return orientation == DeviceOrientation.landscapeLeft ||
        orientation == DeviceOrientation.landscapeRight;
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilds on orientation events like CameraPreview itself does.
    return ValueListenableBuilder<CameraValue>(
      valueListenable: controller,
      builder: (context, value, _) => _buildCover(value),
    );
  }

  Widget _buildCover(CameraValue value) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final boxAspect = constraints.maxWidth / constraints.maxHeight;
        // `aspectRatio` is landscape-defined -> invert for portrait.
        final previewAspect = _isLandscape(value)
            ? value.aspectRatio
            : 1 / value.aspectRatio;
        double w;
        double h;
        if (previewAspect < boxAspect) {
          // Preview narrower than the box -> match width, overflow height.
          w = constraints.maxWidth;
          h = w / previewAspect;
        } else {
          h = constraints.maxHeight;
          w = h * previewAspect;
        }
        return OverflowBox(
          maxWidth: double.infinity,
          maxHeight: double.infinity,
          alignment: Alignment.center,
          child: SizedBox(
            width: w,
            height: h,
            child: CameraPreview(controller),
          ),
        );
      },
    );
  }
}

class _CameraLoadingLayer extends StatelessWidget {
  const _CameraLoadingLayer();

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    // EXACTLY ONE spinner: meal_camera_sheet_test pins the count per state.
    return ColoredBox(
      color: t.bg,
      child: const Center(child: AppSpinner()),
    );
  }
}

class _CameraFailedLayer extends StatelessWidget {
  const _CameraFailedLayer({
    required this.failure,
    required this.onOpenSettings,
  });

  final _CameraFailure failure;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    final denied = failure == _CameraFailure.permissionDenied;
    // NO spinner here: the error state explains, it does not wait. The
    // app's calm state (glyph tile, guidance, soft pill), as in the barcode
    // scanner; the viewfinder's dark theme gives it the dark tokens, so it
    // sits on the same ground as the capture bar below it.
    return ColoredBox(
      key: const ValueKey('meal-camera-failed'),
      color: t.bg,
      child: Center(
        // Scrolls instead of overflowing on a short preview or at 2x text.
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: CalmState(
            icon: AppIcons.noPhotography,
            text: denied
                ? l10n.foodCameraPermissionDeniedMessage
                : l10n.foodCameraUnavailableGalleryMessage,
            actions: [
              if (denied)
                // Design-system pill (F8-10: no colour copies here).
                SoftPillButton(
                  key: const ValueKey('meal-camera-open-settings'),
                  onTap: onOpenSettings,
                  icon: AppIcons.settings,
                  label: l10n.foodOpenSettingsButton,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Soft dark gradients so chips and controls stay readable on bright camera
/// images. The hard `Colors.black`/`Colors.white` here and below are
/// intentional: on a live image a token scrim would haze out in light mode.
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

/// What to aim at, on the live image: a hint pill and corner marks around a
/// square for the plate. Decoration only; taps reach the preview.
class _ViewfinderGuide extends StatelessWidget {
  const _ViewfinderGuide();

  /// Below this viewfinder height (small phone, large text) pill and frame
  /// would crowd the capture bar; the image stays clear instead.
  static const double _minHeight = 260;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxHeight < _minHeight
          ? const SizedBox.shrink()
          : _guide(context, t),
    );
  }

  Widget _guide(BuildContext context, AppTokens t) {
    return IgnorePointer(
      child: Padding(
        // The bottom keeps the frame clear of the capture bar.
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
        child: Column(
          children: [
            Container(
              key: const ValueKey('meal-camera-hint'),
              padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
              // The barcode scanner's hint pill: dark glass on the image.
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.42),
                borderRadius: BorderRadius.circular(rPill),
                border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    AppIcons.photoCamera,
                    size: AppIconSize.meta,
                    color: t.imageAccent,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      context.l10n.foodScanMealHint,
                      textAlign: TextAlign.center,
                      style: AppType.ui(
                        12,
                        weight: FontWeight.w700,
                        color: t.onImage,
                        letterSpacing: -0.1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: CustomPaint(
                      key: const ValueKey('meal-camera-frame'),
                      painter: _FrameCornersPainter(t.imageAccent),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Four rounded corner marks; the frame stays open so the plate is not
/// boxed in.
class _FrameCornersPainter extends CustomPainter {
  const _FrameCornersPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.shortestSide < 40) return;
    final arm = (size.shortestSide * 0.14).clamp(18.0, 36.0);
    const radius = 14.0;
    final paint = Paint()
      ..color = color.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    // Top left, drawn once and mirrored into the other three corners.
    final corner = Path()
      ..moveTo(0, arm)
      ..lineTo(0, radius)
      ..arcToPoint(
        const Offset(radius, 0),
        radius: const Radius.circular(radius),
      )
      ..lineTo(arm, 0);
    for (final (dx, dy) in const [
      (1.0, 1.0),
      (-1.0, 1.0),
      (1.0, -1.0),
      (-1.0, -1.0),
    ]) {
      canvas
        ..save()
        ..translate(dx > 0 ? 0 : size.width, dy > 0 ? 0 : size.height)
        ..scale(dx, dy)
        ..drawPath(corner, paint)
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_FrameCornersPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final eyebrow = l10n.foodEntryAiEyebrow;
    // At 200% the full title can take three lines. Keep the error
    // explanation and camera controls in view on a short phone.
    final short = MediaQuery.sizeOf(context).height < 680 &&
        MediaQuery.textScalerOf(context).scale(16) > 22;
    // Compact title: the height belongs to the viewfinder. The eyebrow is the
    // add sheet's "AI scan" label, so the panel reads as that scan.
    return SheetHeader(
      title: short ? eyebrow : l10n.foodScanMealTitle,
      eyebrow: short
          ? null
          : Text(
              eyebrow.toUpperCase(),
              semanticsLabel: eyebrow,
              style: AppType.sectionEyebrow(context.t.accentText),
            ),
      compact: true,
      onClose: onClose,
      closeKey: const ValueKey('meal-camera-close'),
      closeTooltip: l10n.commonClose,
      padding: const EdgeInsets.fromLTRB(20, 2, 18, 2),
    );
  }
}

/// Bottom bar: gallery, shutter, torch (a spacer while there is none).
class _CaptureBar extends StatelessWidget {
  const _CaptureBar({
    required this.canCapture,
    required this.busy,
    required this.onCapture,
    required this.onGallery,
    required this.torchOn,
    required this.onTorch,
  });

  final bool canCapture;
  final bool busy;
  final VoidCallback onCapture;
  final VoidCallback onGallery;
  final bool torchOn;

  /// Null while the camera is not running or has no torch.
  final VoidCallback? onTorch;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _RoundButton(
          keyValue: const ValueKey('meal-camera-gallery'),
          icon: AppIcons.photoLibrary,
          label: context.l10n.foodFromGalleryTooltip,
          onTap: busy ? null : onGallery,
        ),
        _Shutter(enabled: canCapture, busy: busy, onTap: onCapture),
        if (onTorch == null)
          const SizedBox(width: 48, height: 48)
        else
          _RoundButton(
            keyValue: const ValueKey('meal-camera-torch'),
            icon: torchOn ? AppIcons.flashOn : AppIcons.flashOff,
            label: context.l10n.foodTorchLabel,
            toggled: torchOn,
            onTap: busy ? null : onTorch,
          ),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.keyValue,
    required this.icon,
    required this.label,
    required this.onTap,
    this.toggled,
  });

  final Key keyValue;
  final IconData icon;

  /// The screen reader's name for the icon-only button.
  final String label;
  final VoidCallback? onTap;

  /// Null for a plain button; a toggle fills with the image accent when on,
  /// like the barcode scanner's torch.
  final bool? toggled;

  @override
  Widget build(BuildContext context) {
    final on = toggled ?? false;
    return Semantics(
      button: true,
      enabled: onTap != null,
      toggled: toggled,
      label: label,
      child: Material(
        key: keyValue,
        color: on
            ? context.t.imageAccent.withValues(alpha: 0.92)
            : Colors.black.withValues(alpha: 0.45),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          // A press brightens the glass a step: no ripple, still a state.
          highlightColor: context.t.onImage.withValues(alpha: 0.16),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(
              icon,
              // The lit torch keeps black on the fixed image accent.
              color: on ? Colors.black : context.t.onImage,
              size: AppIconSize.standard,
            ),
          ),
        ),
      ),
    );
  }
}

class _Shutter extends StatelessWidget {
  const _Shutter({required this.enabled, required this.busy, required this.onTap});

  final bool enabled;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: enabled,
      label: context.l10n.foodTakePhotoTooltip,
      child: GestureDetector(
        key: const ValueKey('meal-camera-shutter'),
        onTap: enabled ? onTap : null,
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: 70,
          height: 70,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: context.t.onImage.withValues(alpha: enabled ? 0.95 : 0.4),
              width: 4,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(4.5),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: enabled
                    ? context.t.imageAccent
                    : context.t.onImage.withValues(alpha: 0.4),
              ),
              child: busy
                  ? Center(
                      child: AppSpinner(
                        size: AppIconSize.large,
                        strokeWidth: 2.5,
                        // Black on the fixed image accent, like the torch.
                        color: Colors.black,
                        trackColor: Colors.black.withValues(alpha: 0.2),
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
