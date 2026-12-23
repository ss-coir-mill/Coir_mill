import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/assets/asset_detail_screen.dart';
import 'package:frontend/services/asset_config_service.dart';
import 'package:frontend/services/asset_service.dart';
import 'package:frontend/widgets/document_capture_helper.dart';

final Uint8List _validPngBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class _FakeCapturedXFile extends Fake implements XFile {
  final Uint8List _bytes;
  @override
  final String name;
  @override
  final String? mimeType;

  _FakeCapturedXFile(this._bytes, {required this.name, this.mimeType});

  @override
  Future<Uint8List> readAsBytes() async => _bytes;
}

class _FakeAssetConfigService extends AssetConfigService {
  @override
  bool checkIsSystemAdminSync(BuildContext context) => false;

  @override
  Future<bool> checkIsSystemAdmin(BuildContext context) async => false;

  @override
  Future<List<Map<String, dynamic>>> getDocumentRequirements(
    int assetTypeId, {
    bool includeInactive = false,
  }) async => [];
}

class _FakeAssetService extends AssetService {
  final List<Map<String, dynamic>> docs;
  final Map<int, Uint8List> blobs;
  final List<String> uploadedFileNames = [];
  int _nextDocId = 100;

  _FakeAssetService({required this.docs, required this.blobs});

  @override
  Future<Map<String, dynamic>?> getAssetDetail(int assetId) async {
    return {
      'id': assetId,
      'asset_type_id': 1,
      'asset_type_name': 'Logistics Vehicle',
      'asset_code': 'TN-38-BZ-4500',
      'name': 'Ashok Leyland Tipper',
      'status': 'Active',
      'purchase_cost': 1500000.0,
      'maintenance_records_count': 0,
      'field_values': <dynamic>[],
    };
  }

  @override
  Future<List<Map<String, dynamic>>> getAssetDocuments(
    int assetId, {
    bool includeAllVersions = false,
  }) async {
    lastDocumentError = null;
    return docs.map((d) => Map<String, dynamic>.from(d)).toList();
  }

  @override
  Future<Map<String, dynamic>?> uploadAssetDocument({
    required int assetId,
    required List<int> fileBytes,
    required String fileName,
    required String title,
    int? requirementId,
    String documentCategory = 'General',
    String? provider,
    String? documentNumber,
    String? effectiveDate,
    String? expiryDate,
    String? comments,
  }) async {
    final docId = _nextDocId++;
    uploadedFileNames.add(fileName);
    final created = {
      'id': docId,
      'asset_id': assetId,
      'requirement_id': requirementId,
      'document_category': documentCategory,
      'title': title,
      'document_number': documentNumber,
      'file_name': fileName,
      'file_size': fileBytes.length,
      'mime_type': DocumentCaptureHelper.inferMimeType(fileName),
      'is_expired': false,
      'is_current_version': true,
    };
    docs.add(created);
    blobs[docId] = Uint8List.fromList(fileBytes);
    return created;
  }

  @override
  Future<Uint8List?> downloadAssetDocument(
    int assetId,
    int docId, {
    bool asAttachment = false,
  }) async {
    return blobs[docId];
  }

  @override
  Future<bool> deleteAssetDocument(int assetId, int docId) async {
    docs.removeWhere((d) => d['id'] == docId);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'jwt_token': 'test_token',
      'company_id': 1,
      'custom_base_url': 'https://api.am.veininfotech.com',
    });
  });

  Widget buildHarness({
    required CompanyProvider cp,
    required AssetService assetService,
    required AssetConfigService configService,
    Future<XFile?> Function()? cameraCaptureOverride,
  }) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<CompanyProvider>.value(value: cp),
      ],
      child: MaterialApp(
        home: AssetDetailScreen(
          assetId: 40,
          assetService: assetService,
          configService: configService,
          cameraCaptureOverride: cameraCaptureOverride,
        ),
      ),
    );
  }

  testWidgets(
    'Displays existing uploaded documents and enforces RBAC Upload/Delete vs View/Download',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final fakeDocs = [
        {
          'id': 23,
          'requirement_id': null,
          'document_category': 'Purchase Invoice',
          'title': 'Purchase Invoice',
          'file_name': 'WIN_20261201_14_40_36_Pro.jpg',
          'file_size': 65535,
          'mime_type': 'image/jpeg',
          'is_expired': false,
        },
        {
          'id': 26,
          'requirement_id': null,
          'document_category': 'Insurance',
          'title': 'Insurance Policy',
          'file_name': 'policy.pdf',
          'file_size': 194543,
          'mime_type': 'application/pdf',
          'is_expired': false,
        },
      ];
      final fakeService = _FakeAssetService(
        docs: fakeDocs,
        blobs: {23: _validPngBytes},
      );
      final fakeConfig = _FakeAssetConfigService();

      // View-only user sees documents, View, Download — NOT Upload or Delete
      final cpViewer = CompanyProvider();
      cpViewer.setAvailableEntities(
        userRole: 'Viewer',
        isGlobalAdmin: false,
        companies: [
          {'id': 1, 'name': 'SS Coir Mill'},
        ],
        permissions: ['assets.documents.view'],
      );

      await tester.pumpWidget(
        buildHarness(
          cp: cpViewer,
          assetService: fakeService,
          configService: fakeConfig,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Documents (2)'), findsOneWidget);
      expect(find.text('Purchase Invoice'), findsOneWidget);
      expect(find.text('Insurance Policy'), findsOneWidget);
      expect(find.byKey(const Key('asset_doc_view_23')), findsOneWidget);
      expect(find.byKey(const Key('asset_doc_download_26')), findsOneWidget);
      expect(find.byKey(const Key('asset_detail_upload_doc_btn')), findsNothing);
      expect(find.byKey(const Key('asset_doc_delete_23')), findsNothing);

      // Tapping View opens in-app image preview dialog with InteractiveViewer
      await tester.ensureVisible(find.byKey(const Key('asset_doc_view_23')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('asset_doc_view_23')));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Take Photo shows Preview, supports Retake and Use Photo, uploads, and refreshes Documents list',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final fakeService = _FakeAssetService(
        docs: [
          {
            'id': 23,
            'requirement_id': null,
            'document_category': 'Purchase Invoice',
            'title': 'Existing Invoice',
            'file_name': 'existing.png',
            'file_size': _validPngBytes.length,
            'mime_type': 'image/png',
            'is_expired': false,
          },
        ],
        blobs: {23: _validPngBytes},
      );
      final fakeConfig = _FakeAssetConfigService();

      final cpManager = CompanyProvider();
      cpManager.setAvailableEntities(
        userRole: 'Manager',
        isGlobalAdmin: false,
        companies: [
          {'id': 1, 'name': 'SS Coir Mill'},
        ],
        permissions: [
          'assets.documents.view',
          'assets.documents.upload',
          'assets.documents.delete',
        ],
      );

      int captureCount = 0;
      Future<XFile?> mockCameraCapture() async {
        captureCount++;
        return _FakeCapturedXFile(
          _validPngBytes,
          name: captureCount == 1 ? 'first_shot.png' : 'second_retake.png',
          mimeType: 'image/png',
        );
      }

      await tester.pumpWidget(
        buildHarness(
          cp: cpManager,
          assetService: fakeService,
          configService: fakeConfig,
          cameraCaptureOverride: mockCameraCapture,
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('asset_detail_upload_doc_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('asset_detail_upload_doc_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Choose File'), findsOneWidget);
      expect(find.text('Take Photo'), findsOneWidget);

      // Capture -> Preview -> Retake -> Confirm
      await tester.tap(find.text('Take Photo'));
      await tester.pumpAndSettle();

      expect(find.text('Preview Captured Photo'), findsOneWidget);
      expect(find.textContaining('first_shot.png'), findsOneWidget);

      await tester.tap(find.text('Retake'));
      await tester.pumpAndSettle();

      expect(find.text('Preview Captured Photo'), findsOneWidget);
      expect(find.textContaining('second_retake.png'), findsOneWidget);

      await tester.tap(find.text('Use Photo'));
      await tester.pumpAndSettle();

      expect(find.textContaining('second_retake.png'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Document Title *'),
        'Captured Asset Photo',
      );
      await tester.pumpAndSettle();

      // Submit via modal 'Upload Document' button (last one is modal action button)
      await tester.tap(find.text('Upload Document').last);
      await tester.pumpAndSettle();

      expect(fakeService.uploadedFileNames, equals(['second_retake.png']));
      expect(find.text('Documents (2)'), findsOneWidget);
      expect(find.text('Captured Asset Photo'), findsOneWidget);
    },
  );

  testWidgets(
    'DocumentCaptureHelper handles camera permission denied and unavailable camera gracefully',
    (tester) async {
      BuildContext? capturedCtx;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                capturedCtx = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final denied = await DocumentCaptureHelper.takePhotoWithPreview(
        capturedCtx!,
        cameraCaptureOverride: () async {
          throw PlatformException(code: 'camera_access_denied', message: 'User denied permission');
        },
      );
      expect(denied, isNull);
      await tester.pump();
      expect(find.textContaining('Camera permission denied'), findsOneWidget);

      ScaffoldMessenger.of(capturedCtx!).hideCurrentSnackBar();
      await tester.pumpAndSettle();

      final missingPlugin = await DocumentCaptureHelper.takePhotoWithPreview(
        capturedCtx!,
        cameraCaptureOverride: () async {
          throw MissingPluginException('No camera implementation');
        },
      );
      expect(missingPlugin, isNull);
      await tester.pumpAndSettle();
      expect(find.textContaining('Camera capture is not supported'), findsOneWidget);
    },
  );
}
