import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/app_update_service.dart';
import 'package:frontend/utils/employee_type_helper.dart';
import 'package:frontend/widgets/app_update_dialog.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppUpdateService.resetSessionForTest();
  });

  group('EmployeeTypeHelper', () {
    test('exposes all 5 canonical employee types and defaults empty/null to Company Employee', () {
      expect(
        EmployeeTypeHelper.options,
        const [
          'Company Employee',
          'External Employee',
          'Intern / Trainee',
          'Temporary / Seasonal',
          'Consultant',
        ],
      );
      expect(EmployeeTypeHelper.normalize(null), 'Company Employee');
      expect(EmployeeTypeHelper.normalize(''), 'Company Employee');
      expect(EmployeeTypeHelper.normalize('contractor'), 'External Employee');
      expect(EmployeeTypeHelper.normalize('intern'), 'Intern / Trainee');
      expect(EmployeeTypeHelper.normalize('Seasonal'), 'Temporary / Seasonal');
      expect(EmployeeTypeHelper.normalize('Consultant'), 'Consultant');
    });
  });

  group('Update Now Unsaved Work Guard', () {
    testWidgets('pauses automatic check when unsaved work is registered and warns in dialog', (tester) async {
      SharedPreferences.setMockInitialValues({'custom_base_url': 'https://api.am.veininfotech.com'});
      AppUpdateService.registerUnsavedWork('General Transaction');
      expect(AppUpdateService.hasUnsavedWork, isTrue);

      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'Accountant',
        isGlobalAdmin: false,
        companies: [
          {'id': 100008, 'name': 'SS Coir Mill'},
        ],
        permissions: ['ledger.daily.view'],
      );

      const sampleUpdate = AppUpdateInfo(
        latestVersion: '1.0.99',
        buildNumber: 99,
        tag: 'v1.0.99',
        releaseNotes: 'Test update',
        mandatory: false,
        apkUrl: 'https://api.am.veininfotech.com/app/download-apk',
        directApkUrl: '',
        repoReleasesUrl: 'https://am.veininfotech.com',
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<CompanyProvider>.value(
          value: cp,
          child: const MaterialApp(
            home: Scaffold(
              body: AppUpdateDialog(update: sampleUpdate),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Update Status:'), findsOneWidget);
      expect(find.text('Paused (unsaved work open)'), findsOneWidget);

      AppUpdateService.unregisterUnsavedWork('General Transaction');
      expect(AppUpdateService.hasUnsavedWork, isFalse);
    });
  });
}
