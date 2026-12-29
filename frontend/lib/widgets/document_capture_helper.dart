import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_file/open_file.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/pdf_invoice_service.dart';
import '../utils/web_camera_capture_stub.dart'
    if (dart.library.js_interop) '../utils/web_camera_capture_web.dart';

class PickedDocumentAttachment {
  final String fileName;
  final Uint8List bytes;
  final String mimeType;

  const PickedDocumentAttachment({
    required this.fileName,
    required this.bytes,
    required this.mimeType,
  });

  int get sizeBytes => bytes.length;
  bool get isImage => DocumentCaptureHelper.isImageFile(fileName, mimeType);
}

enum _PhotoPreviewAction { confirm, retake, cancel }

class DocumentCaptureHelper {
  static const int maxDocumentBytes = 10 * 1024 * 1024;

  static String inferMimeType(String fileName, [String? explicitMime]) {
    final clean = (explicitMime ?? '').trim().toLowerCase();
    if (clean.isNotEmpty && clean != 'application/octet-stream') {
      return clean;
    }
    final ext = p.extension(fileName.trim()).toLowerCase();
    switch (ext) {
      case '.pdf':
        return 'application/pdf';
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.png':
        return 'image/png';
      case '.webp':
        return 'image/webp';
      case '.gif':
        return 'image/gif';
      case '.bmp':
        return 'image/bmp';
      default:
        return 'application/octet-stream';
    }
  }

  static bool isImageFile(String fileName, [String? mimeType]) {
    final mime = inferMimeType(fileName, mimeType);
    return mime.startsWith('image/');
  }

  static String formatFileSize(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }

  static Future<PickedDocumentAttachment?> pickFile(
    BuildContext context, {
    int maxBytes = maxDocumentBytes,
  }) async {
    try {
      final files = await FilePicker.pickFiles();
      if (files.isEmpty) return null;

      final f = files.first;
      Uint8List? bytes;
      try {
        bytes = await f.readAsBytes();
      } catch (_) {
        if (!kIsWeb && f.path != null) {
          final localFile = File(f.path!);
          if (localFile.existsSync()) {
            bytes = await localFile.readAsBytes();
          }
        }
      }

      if (bytes == null || bytes.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not read selected file. Please try another file.'),
              backgroundColor: Colors.red,
            ),
          );
        }
        return null;
      }

      if (bytes.length > maxBytes) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'File "${f.name}" (${formatFileSize(bytes.length)}) exceeds the 10 MB limit.',
              ),
              backgroundColor: Colors.red,
            ),
          );
        }
        return null;
      }

      return PickedDocumentAttachment(
        fileName: f.name,
        bytes: bytes,
        mimeType: inferMimeType(f.name),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('File selection error: $e'), backgroundColor: Colors.red),
        );
      }
      return null;
    }
  }

  static Future<PickedDocumentAttachment?> takePhotoWithPreview(
    BuildContext context, {
    Future<XFile?> Function()? cameraCaptureOverride,
    int maxBytes = maxDocumentBytes,
  }) async {
    while (context.mounted) {
      XFile? captured;
      try {
        if (cameraCaptureOverride != null) {
          captured = await cameraCaptureOverride();
        } else if (kIsWeb) {
          captured = await captureWebCameraPhoto(context);
        } else {
          final picker = ImagePicker();
          captured = await picker.pickImage(
            source: ImageSource.camera,
            imageQuality: 85,
            maxWidth: 1920,
            maxHeight: 1920,
          );
        }
      } on CameraCaptureCancelledException {
        return null;
      } on CameraCaptureErrorException catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e.message), backgroundColor: Colors.orange.shade800),
          );
        }
        return null;
      } on PlatformException catch (e) {
        final code = e.code.toLowerCase();
        final isDenied = code.contains('denied') ||
            code.contains('permission') ||
            code.contains('restricted');
        final msg = isDenied
            ? 'Camera permission denied. Please allow camera access in device settings or use Choose File.'
            : 'Camera is unavailable on this device (${e.message ?? e.code}). Please use Choose File.';
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg), backgroundColor: Colors.orange.shade800),
          );
        }
        return null;
      } on StateError {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text(
                'Device camera capture is not supported in this desktop session. Please use Choose File or capture from Mobile/Web.',
              ),
              backgroundColor: Colors.orange.shade800,
            ),
          );
        }
        return null;
      } on MissingPluginException {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text(
                'Camera capture is not supported in this desktop environment. Please use Choose File.',
              ),
              backgroundColor: Colors.orange.shade800,
            ),
          );
        }
        return null;
      } on UnsupportedError {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text(
                'Camera is unavailable on this platform. Please use Choose File.',
              ),
              backgroundColor: Colors.orange.shade800,
            ),
          );
        }
        return null;
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Could not open camera ($e). Please use Choose File.'),
              backgroundColor: Colors.orange.shade800,
            ),
          );
        }
        return null;
      }

      if (captured == null || !context.mounted) return null;

      Uint8List bytes;
      try {
        bytes = await captured.readAsBytes();
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to read captured photo: $e'),
              backgroundColor: Colors.red,
            ),
          );
        }
        return null;
      }

      if (bytes.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Captured photo is empty. Please retake or choose a file.'),
              backgroundColor: Colors.red,
            ),
          );
        }
        return null;
      }

      if (bytes.length > maxBytes) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Captured photo (${formatFileSize(bytes.length)}) exceeds 10 MB limit.',
              ),
              backgroundColor: Colors.red,
            ),
          );
        }
        return null;
      }

      String rawName = captured.name.trim();
      if (rawName.isEmpty || !rawName.contains('.')) {
        rawName = 'camera_${DateTime.now().millisecondsSinceEpoch}.jpg';
      }

      if (!context.mounted) return null;
      final action = await _showCapturedPhotoPreviewDialog(
        context,
        bytes: bytes,
        fileName: rawName,
      );

      if (action == _PhotoPreviewAction.confirm) {
        return PickedDocumentAttachment(
          fileName: rawName,
          bytes: bytes,
          mimeType: inferMimeType(rawName, captured.mimeType),
        );
      } else if (action == _PhotoPreviewAction.retake) {
        continue;
      } else {
        return null;
      }
    }
    return null;
  }

  static Future<_PhotoPreviewAction?> _showCapturedPhotoPreviewDialog(
    BuildContext context, {
    required Uint8List bytes,
    required String fileName,
  }) {
    return showDialog<_PhotoPreviewAction>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.camera_alt_outlined, color: Colors.teal),
            SizedBox(width: 8),
            Expanded(child: Text('Preview Captured Photo')),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    color: Colors.black12,
                    child: Image.memory(
                      bytes,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Center(
                        child: Text('Unable to render image preview'),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '$fileName • ${formatFileSize(bytes.length)}',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, _PhotoPreviewAction.cancel),
            child: const Text('Cancel'),
          ),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(ctx, _PhotoPreviewAction.retake),
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Retake'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, _PhotoPreviewAction.confirm),
            icon: const Icon(Icons.check, size: 18),
            label: const Text('Use Photo'),
          ),
        ],
      ),
    );
  }

  static Future<void> viewDocumentBytes(
    BuildContext context, {
    required Uint8List bytes,
    required String fileName,
    String? mimeType,
  }) async {
    if (bytes.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Document payload is empty.')),
        );
      }
      return;
    }

    final resolvedMime = inferMimeType(fileName, mimeType);
    if (isImageFile(fileName, resolvedMime)) {
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.image_outlined, color: Colors.teal),
              const SizedBox(width: 8),
              Expanded(
                child: Text(fileName, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640, maxHeight: 520),
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 4.0,
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Could not decode image preview.'),
                ),
              ),
            ),
          ),
          actions: [
            TextButton.icon(
              icon: const Icon(Icons.download),
              label: const Text('Download'),
              onPressed: () => saveDocumentBytes(
                ctx,
                bytes: bytes,
                fileName: fileName,
                mimeType: resolvedMime,
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      return;
    }

    if (kIsWeb) {
      if (resolvedMime == 'application/pdf') {
        await Printing.sharePdf(bytes: bytes, filename: fileName);
      } else {
        final uri = Uri.dataFromBytes(bytes, mimeType: resolvedMime);
        await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
      return;
    }

    try {
      final tempDir = await getTemporaryDirectory();
      final safeName = p.basename(fileName).isNotEmpty ? p.basename(fileName) : 'document.bin';
      final filePath = p.join(tempDir.path, safeName);
      await File(filePath).writeAsBytes(bytes);
      final opened = await PdfInvoiceService.openFile(filePath);
      if (!opened) {
        final res = await OpenFile.open(filePath);
        if (res.type != ResultType.done && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Saved temporary file to $filePath: ${res.message}')),
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error opening file: $e')),
        );
      }
    }
  }

  static Future<String?> saveDocumentBytes(
    BuildContext context, {
    required Uint8List bytes,
    required String fileName,
    String? mimeType,
  }) async {
    if (bytes.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Document payload is empty.')),
        );
      }
      return null;
    }

    final resolvedMime = inferMimeType(fileName, mimeType);
    if (kIsWeb) {
      if (resolvedMime == 'application/pdf') {
        await Printing.sharePdf(bytes: bytes, filename: fileName);
      } else {
        final uri = Uri.dataFromBytes(bytes, mimeType: resolvedMime);
        await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Downloaded $fileName')),
        );
      }
      return fileName;
    }

    try {
      Directory targetDir = await PdfInvoiceService.getSafeDownloadsDirectory();
      final base = p.basenameWithoutExtension(fileName).isNotEmpty
          ? p.basenameWithoutExtension(fileName)
          : 'document';
      final ext = p.extension(fileName);
      String candidate = p.join(targetDir.path, '$base$ext');
      int idx = 1;
      while (File(candidate).existsSync()) {
        candidate = p.join(targetDir.path, '${base}_$idx$ext');
        idx++;
      }

      try {
        await File(candidate).writeAsBytes(bytes);
      } catch (_) {
        targetDir = await getApplicationDocumentsDirectory();
        candidate = p.join(targetDir.path, '$base$ext');
        int idx2 = 1;
        while (File(candidate).existsSync()) {
          candidate = p.join(targetDir.path, '${base}_$idx2$ext');
          idx2++;
        }
        await File(candidate).writeAsBytes(bytes);
      }

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved to ${p.basename(candidate)}'),
            action: SnackBarAction(
              label: 'Open',
              onPressed: () => PdfInvoiceService.openFile(candidate),
            ),
          ),
        );
      }
      return candidate;
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download failed: $e'), backgroundColor: Colors.red),
        );
      }
      return null;
    }
  }
}
