import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../services/asset_service.dart';
import 'document_capture_helper.dart';

IconData assetCategoryIconData(String? iconName) {
  switch ((iconName ?? '').trim().toLowerCase()) {
    case 'directions_car':
      return Icons.directions_car;
    case 'local_shipping':
      return Icons.local_shipping;
    case 'bolt':
      return Icons.bolt;
    case 'computer':
      return Icons.computer;
    case 'agriculture':
      return Icons.agriculture;
    case 'warehouse':
      return Icons.warehouse;
    case 'construction':
      return Icons.construction;
    case 'devices':
      return Icons.devices;
    case 'precision_manufacturing':
      return Icons.precision_manufacturing;
    default:
      return Icons.category;
  }
}

/// Renders an authenticated asset's picture cleanly with fallback category icon.
class AssetPictureThumbnail extends StatefulWidget {
  final int assetId;
  final int? primaryImageId;
  final String? categoryIcon;
  final double size;
  final double borderRadius;
  final Uint8List? previewBytes;

  const AssetPictureThumbnail({
    super.key,
    required this.assetId,
    this.primaryImageId,
    this.categoryIcon,
    this.size = 44.0,
    this.borderRadius = 10.0,
    this.previewBytes,
  });

  @override
  State<AssetPictureThumbnail> createState() => _AssetPictureThumbnailState();
}

class _AssetPictureThumbnailState extends State<AssetPictureThumbnail> {
  final AssetService _assetService = AssetService();
  Uint8List? _bytes;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadIfNeeded();
  }

  @override
  void didUpdateWidget(covariant AssetPictureThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assetId != widget.assetId ||
        oldWidget.primaryImageId != widget.primaryImageId ||
        oldWidget.previewBytes != widget.previewBytes) {
      _bytes = null;
      _loadIfNeeded();
    }
  }

  Future<void> _loadIfNeeded() async {
    if (widget.previewBytes != null) {
      _bytes = widget.previewBytes;
      return;
    }
    if (widget.primaryImageId == null || widget.assetId <= 0) return;
    setState(() => _loading = true);
    final data = await _assetService.getAssetPictureBytes(
      widget.assetId,
      imageVersionId: widget.primaryImageId,
    );
    if (!mounted) return;
    setState(() {
      _bytes = data;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final effective = widget.previewBytes ?? _bytes;
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: Colors.teal.shade50,
        borderRadius: BorderRadius.circular(widget.borderRadius),
        border: Border.all(color: Colors.teal.shade200),
      ),
      clipBehavior: Clip.antiAlias,
      child: effective != null
          ? Image.memory(
              effective,
              width: widget.size,
              height: widget.size,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _fallbackIcon(),
            )
          : (_loading
              ? const Center(
                  child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                )
              : _fallbackIcon()),
    );
  }

  Widget _fallbackIcon() {
    return Center(
      child: Icon(
        assetCategoryIconData(widget.categoryIcon),
        color: Colors.teal.shade700,
        size: widget.size * 0.5,
      ),
    );
  }
}

/// Helper to pick or capture an Asset Picture with image type & 5 MB size validation.
Future<PickedDocumentAttachment?> pickOrCaptureAssetPicture(
  BuildContext context, {
  required bool fromCamera,
}) async {
  const maxPictureBytes = 5 * 1024 * 1024;
  const allowedExts = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'};

  PickedDocumentAttachment? picked;
  if (fromCamera) {
    picked = await DocumentCaptureHelper.takePhotoWithPreview(context);
  } else {
    picked = await DocumentCaptureHelper.pickFile(
      context,
      maxBytes: maxPictureBytes,
    );
  }
  if (picked == null) return null;

  final ext = picked.fileName.contains('.')
      ? picked.fileName.split('.').last.toLowerCase()
      : '';
  if (!allowedExts.contains(ext) && !picked.mimeType.startsWith('image/')) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Invalid image file type. Please choose JPG, PNG, or WEBP.'),
          backgroundColor: Colors.red,
        ),
      );
    }
    return null;
  }
  if (picked.bytes.length > maxPictureBytes) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Asset Picture exceeds maximum allowed size of 5 MB.'),
          backgroundColor: Colors.red,
        ),
      );
    }
    return null;
  }
  return picked;
}
