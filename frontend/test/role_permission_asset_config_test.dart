import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/screens/admin/role_permission_screen.dart';

void main() {
  group('Setting & Config / System / Role Permission - Asset Configuration Tests', () {
    testWidgets('Module name formatting for assets and universal_assets', (tester) async {
      // Test that assets and universal_assets format to "Assets & Equipment"
      expect(
        RolePermissionScreen.formatModuleName('assets'),
        equals('Assets & Equipment'),
      );
      expect(
        RolePermissionScreen.formatModuleName('universal_assets'),
        equals('Assets & Equipment'),
      );
    });

    testWidgets('Screen and process name formatting for Asset Configuration', (tester) async {
      expect(
        RolePermissionScreen.formatProcessName('asset configuration'),
        equals('Asset Configuration'),
      );
      expect(
        RolePermissionScreen.formatProcessName('asset_configuration'),
        equals('Asset Configuration'),
      );
      expect(
        RolePermissionScreen.formatProcessName('universal assets'),
        equals('Asset Register'),
      );
      expect(
        RolePermissionScreen.formatProcessName('asset maintenance'),
        equals('Asset Maintenance'),
      );
      expect(
        RolePermissionScreen.formatProcessName('asset reports'),
        equals('Asset Reports'),
      );
    });

    testWidgets('Module icon resolves to precision manufacturing for assets and universal_assets', (tester) async {
      expect(
        RolePermissionScreen.getModuleIcon('assets'),
        equals(Icons.precision_manufacturing_outlined),
      );
      expect(
        RolePermissionScreen.getModuleIcon('universal_assets'),
        equals(Icons.precision_manufacturing_outlined),
      );
    });
  });
}
