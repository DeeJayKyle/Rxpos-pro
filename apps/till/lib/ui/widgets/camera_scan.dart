import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../scan/barcode_read.dart';
import '../theme.dart';
import 'glass.dart';

/// Barcode scanning with the device's camera, with no USB scanner (RxPOS src/camscan.tsx): Android phones and tablets,
/// and Windows computers with a webcam. Tests switch it on and stand in for the camera.
final cameraScanOnProvider = Provider<bool>((ref) => !kIsWeb && (Platform.isAndroid || Platform.isWindows));

/// Opens the camera and gives back the code read, or null when closed. Tests swap it for one that returns a code.
final cameraScannerProvider = Provider<Future<String?> Function(BuildContext)>((ref) => showCameraScanner);

/// The camera button beside a search or scan box.
class CameraScanButton extends ConsumerWidget {
  const CameraScanButton({super.key, required this.onCode, this.tooltip = 'Scan with the camera'});
  final ValueChanged<String> onCode;
  final String tooltip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(cameraScanOnProvider)) return const SizedBox.shrink();
    return IconButton(
      key: const Key('camera-scan'),
      tooltip: tooltip,
      icon: Icon(Icons.photo_camera_outlined, color: Palette.quiet),
      onPressed: () async {
        final code = await ref.read(cameraScannerProvider)(context);
        if (code != null && code.trim().isNotEmpty) onCode(code.trim());
      },
    );
  }
}

/// The camera, full width, reading what it sees about twice a second until a barcode is read or the box is closed.
Future<String?> showCameraScanner(BuildContext context) => showGlass<String>(context: context, builder: (_) => const _Scanner());

/// Opens the camera to photograph a page (a supplier's invoice) and gives back the photo, or null when closed.
/// Tests swap it for one that returns a picture.
final cameraPhotoProvider = Provider<Future<Uint8List?> Function(BuildContext)>((ref) => showCameraPhoto);

Future<Uint8List?> showCameraPhoto(BuildContext context) async =>
    await showGlass<Object>(context: context, builder: (_) => const _Scanner(photo: true)) as Uint8List?;

class _Scanner extends StatefulWidget {
  const _Scanner({this.photo = false});
  final bool photo; // a still of a page, taken when asked, in place of reading barcodes
  @override
  State<_Scanner> createState() => _ScannerState();
}

class _ScannerState extends State<_Scanner> {
  CameraController? _camera;
  String? _problem;
  bool _torch = false;
  bool _closed = false;
  List<CameraDescription> _all = const [];
  int _which = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      _all = await availableCameras();
      if (_all.isEmpty) return setState(() => _problem = 'No camera was found on this device.');
      // the back camera on a phone; the first one on a computer
      final back = _all.indexWhere((c) => c.lensDirection == CameraLensDirection.back);
      if (_camera == null && back >= 0) _which = back;
      final old = _camera;
      final c = CameraController(_all[_which], widget.photo ? ResolutionPreset.veryHigh : ResolutionPreset.high, enableAudio: false);
      await c.initialize();
      await old?.dispose();
      if (!mounted || _closed) return await c.dispose();
      setState(() {
        _camera = c;
        _torch = false;
      });
      if (!widget.photo) unawaited(_look(c));
    } on CameraException catch (e) {
      if (mounted) setState(() => _problem = e.code == 'CameraAccessDenied' ? 'The camera is not allowed. Allow it in the device\'s settings.' : 'The camera could not start: ${e.description ?? e.code}');
    } on Object catch (e) {
      if (mounted) setState(() => _problem = 'The camera could not start: $e');
    }
  }

  /// Takes a still about twice a second and reads it away from the screen's thread.
  Future<void> _look(CameraController c) async {
    while (mounted && !_closed && identical(c, _camera)) {
      try {
        final shot = await c.takePicture();
        final bytes = await shot.readAsBytes();
        unawaited(File(shot.path).delete().catchError((_) => File(shot.path)));
        final code = await compute(readBarcode, bytes);
        if (code != null && mounted && !_closed) {
          _closed = true;
          await HapticFeedback.mediumImpact();
          await SystemSound.play(SystemSoundType.click);
          if (mounted) Navigator.pop(context, code);
          return;
        }
      } on Object {
        // a frame that could not be taken: try again
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
  }

  bool _taking = false;

  /// Takes the photo of the page and gives it back.
  Future<void> _take(CameraController c) async {
    if (_taking) return;
    setState(() => _taking = true);
    try {
      final shot = await c.takePicture();
      final bytes = await shot.readAsBytes();
      unawaited(File(shot.path).delete().catchError((_) => File(shot.path)));
      await SystemSound.play(SystemSoundType.click);
      _closed = true;
      if (mounted) Navigator.pop(context, bytes);
    } on Object catch (e) {
      if (mounted) setState(() => _problem = 'The photo could not be taken: $e');
    } finally {
      if (mounted) setState(() => _taking = false);
    }
  }

  @override
  void dispose() {
    _closed = true;
    _camera?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _camera;
    return AlertDialog(
      title: Text(widget.photo ? 'Photograph the invoice' : 'Scan with the camera'),
      content: SizedBox(
        width: 560,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AspectRatio(
              aspectRatio: c != null && c.value.isInitialized ? c.value.aspectRatio : 4 / 3,
              child: _problem != null
                  ? Center(child: Padding(padding: const EdgeInsets.all(16), child: Text(_problem!, textAlign: TextAlign.center, style: TextStyle(fontSize: 15.5, color: Palette.bad))))
                  : c == null || !c.value.isInitialized
                      ? const Center(child: CircularProgressIndicator())
                      : Stack(fit: StackFit.expand, children: [
                          CameraPreview(c),
                          // where to hold the barcode
                          if (!widget.photo) Center(
                            child: FractionallySizedBox(
                              widthFactor: 0.75,
                              heightFactor: 0.4,
                              child: DecoratedBox(decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 2.5), borderRadius: BorderRadius.circular(8))),
                            ),
                          ),
                        ]),
            ),
          ),
          const SizedBox(height: 10),
          Text(
              widget.photo
                  ? 'Lay the page flat in good light and fill the picture with it, the whole page sharp and straight.'
                  : 'Hold the barcode inside the frame, steady, with light on it. It is read by itself.',
              style: TextStyle(fontSize: 15, color: Palette.quiet)),
        ]),
      ),
      actions: [
        if (_all.length > 1)
          TextButton.icon(
            onPressed: () {
              _which = (_which + 1) % _all.length;
              unawaited(_open());
            },
            icon: const Icon(Icons.cameraswitch_outlined, size: 18),
            label: const Text('Other camera'),
          ),
        if (c != null && c.value.isInitialized && c.description.lensDirection == CameraLensDirection.back)
          TextButton.icon(
            onPressed: () async {
              try {
                await c.setFlashMode(_torch ? FlashMode.off : FlashMode.torch);
                setState(() => _torch = !_torch);
              } on Object {
                // no torch on this camera
              }
            },
            icon: Icon(_torch ? Icons.flashlight_off_outlined : Icons.flashlight_on_outlined, size: 18),
            label: Text(_torch ? 'Light off' : 'Light'),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        if (widget.photo)
          FilledButton.icon(
            key: const Key('take-photo'),
            onPressed: c == null || !c.value.isInitialized || _taking ? null : () => _take(c),
            icon: const Icon(Icons.photo_camera, size: 18),
            label: const Text('Take the photo'),
          ),
      ],
    );
  }
}
