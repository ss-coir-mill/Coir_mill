import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

class CameraCaptureCancelledException implements Exception {
  const CameraCaptureCancelledException();
}

class CameraCaptureErrorException implements Exception {
  final String message;
  const CameraCaptureErrorException(this.message);
}

Future<XFile?> captureWebCameraPhoto(BuildContext context) async {
  throw UnsupportedError('Web camera capture is only supported on Web.');
}
