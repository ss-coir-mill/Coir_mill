import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:web/web.dart' as web;

import 'web_camera_capture_stub.dart';
export 'web_camera_capture_stub.dart'
    show CameraCaptureCancelledException, CameraCaptureErrorException;

int _nextWebCameraViewSeq = 0;

Future<XFile?> captureWebCameraPhoto(BuildContext context) async {
  final mediaDevices = web.window.navigator.mediaDevices;
  web.MediaStream? stream;
  try {
    final constraints = <String, dynamic>{
      'video': <String, dynamic>{
        'facingMode': 'environment',
        'width': <String, dynamic>{'ideal': 1280},
        'height': <String, dynamic>{'ideal': 720},
      },
      'audio': false,
    }.jsify() as web.MediaStreamConstraints;
    stream = await mediaDevices.getUserMedia(constraints).toDart;
  } catch (e) {
    final err = e.toString().toLowerCase();
    if (err.contains('notallowed') || err.contains('permission')) {
      throw const CameraCaptureErrorException(
        'Camera permission denied in browser. Please allow camera access in your browser site settings or use Choose File.',
      );
    }
    if (err.contains('notfound') || err.contains('overconstrained')) {
      throw const CameraCaptureErrorException(
        'No camera device was detected on this system. Please connect a camera or use Choose File.',
      );
    }
    throw CameraCaptureErrorException(
      'Unable to start browser camera ($e). Please verify camera permission or use Choose File.',
    );
  }

  final activeStream = stream;
  if (!context.mounted) {
    _stopStream(activeStream);
    return null;
  }

  final video = web.HTMLVideoElement()
    ..autoplay = true
    ..muted = true
    ..playsInline = true
    ..srcObject = activeStream;
  video.style.width = '100%';
  video.style.height = '100%';
  video.style.objectFit = 'cover';
  video.style.borderRadius = '8px';

  final viewType = 'trakly_web_cam_${_nextWebCameraViewSeq++}';
  ui_web.platformViewRegistry.registerViewFactory(
    viewType,
    (int viewId) => video,
  );

  try {
    await video.play().toDart;
  } catch (_) {}

  try {
    if (!context.mounted) return null;
    final XFile? captured = await showDialog<XFile?>(
      context: context,
      barrierDismissible: false,
      builder: (dlgCtx) {
        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.camera_alt, color: Colors.teal),
              SizedBox(width: 8),
              Expanded(child: Text('Camera Capture')),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 420),
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  color: Colors.black,
                  child: HtmlElementView(viewType: viewType),
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx, null),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.camera),
              label: const Text('Capture Photo'),
              onPressed: () {
                final w = video.videoWidth > 0 ? video.videoWidth : 1280;
                final h = video.videoHeight > 0 ? video.videoHeight : 720;
                final canvas = web.HTMLCanvasElement()
                  ..width = w
                  ..height = h;
                final ctx2d = canvas.getContext('2d') as web.CanvasRenderingContext2D?;
                if (ctx2d == null) {
                  Navigator.pop(dlgCtx, null);
                  return;
                }
                ctx2d.drawImage(video, 0, 0, w.toDouble(), h.toDouble());
                final dataUrl = canvas.toDataURL('image/jpeg', 0.90.toJS);
                final commaIdx = dataUrl.indexOf(',');
                if (commaIdx < 0) {
                  Navigator.pop(dlgCtx, null);
                  return;
                }
                final bytes = base64Decode(dataUrl.substring(commaIdx + 1));
                final fileName = 'camera_${DateTime.now().millisecondsSinceEpoch}.jpg';
                Navigator.pop(
                  dlgCtx,
                  XFile.fromData(
                    Uint8List.fromList(bytes),
                    name: fileName,
                    mimeType: 'image/jpeg',
                  ),
                );
              },
            ),
          ],
        );
      },
    );
    return captured;
  } finally {
    _stopStream(activeStream);
  }
}

void _stopStream(web.MediaStream stream) {
  try {
    final tracks = stream.getTracks().toDart;
    for (final t in tracks) {
      t.stop();
    }
  } catch (_) {}
}
