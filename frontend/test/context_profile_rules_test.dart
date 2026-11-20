import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Organization and Company Context Resolution Rules', () {
    late CompanyProvider companyProvider;
    late ApiService apiService;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      companyProvider = CompanyProvider();
      apiService = ApiService();
    });

    test('1. System-level Super Admin with no org or company selected displays Global / Global', () {
      companyProvider.currentRole = 'SuperAdmin';
      companyProvider.userGlobalRole = 'SuperAdmin';
      companyProvider.isGlobalAdmin = true;
      companyProvider.currentOrgId = null;
      companyProvider.currentOrgName = null;
      companyProvider.currentCompanyId = null;
      companyProvider.companyName = 'Account Manager';

      expect(companyProvider.displayOrgName, equals('Global'));
      expect(companyProvider.displayCompanyName, equals('Global'));
    });

    test('2. System-level Super Admin with organization selected but no company displays Selected Org / Global', () async {
      companyProvider.currentRole = 'SuperAdmin';
      companyProvider.userGlobalRole = 'SuperAdmin';
      companyProvider.isGlobalAdmin = true;

      companyProvider.setAvailableEntities(
        orgs: [
          {'id': 10, 'name': 'SS Group of Companies'},
          {'id': 20, 'name': 'Delta Enterprises'},
        ],
        companies: [],
      );

      await companyProvider.setActiveOrganisation(apiService, 10, 'SS Group of Companies');

      expect(companyProvider.currentOrgId, equals(10));
      expect(companyProvider.displayOrgName, equals('SS Group of Companies'));
      expect(companyProvider.displayCompanyName, equals('Global'));
    });

    test('3. System-level Super Admin with company selected displays Parent Org / Selected Company', () async {
      companyProvider.currentRole = 'SuperAdmin';
      companyProvider.userGlobalRole = 'SuperAdmin';
      companyProvider.isGlobalAdmin = true;

      companyProvider.setAvailableEntities(
        orgs: [
          {'id': 10, 'name': 'SS Group of Companies'},
        ],
        companies: [
          {'id': 101, 'name': 'SS Coir Mills', 'organisation_id': 10},
          {'id': 102, 'name': 'SS Coir Substrates', 'organisation_id': 10},
        ],
      );

      await companyProvider.setActiveCompany(apiService, {
        'id': 101,
        'name': 'SS Coir Mills',
        'organisation_id': 10,
        'role': 'CompanyAdmin',
        'permissions': ['*'],
      });

      expect(companyProvider.currentCompanyId, equals(101));
      expect(companyProvider.displayOrgName, equals('SS Group of Companies'));
      expect(companyProvider.displayCompanyName, equals('SS Coir Mills'));
    });

    test('4. Organization-level user with no company selected displays Authorized Org / Global', () {
      companyProvider.currentRole = 'OrgAdmin';
      companyProvider.userGlobalRole = 'OrgAdmin';
      companyProvider.isGlobalAdmin = false;
      companyProvider.currentCompanyId = null;
      companyProvider.companyName = 'Account Manager';

      companyProvider.setAvailableEntities(
        orgs: [
          {'id': 10, 'name': 'SS Group of Companies'},
        ],
        companies: [
          {'id': 101, 'name': 'SS Coir Mills', 'organisation_id': 10},
        ],
      );

      companyProvider.currentOrgId = 10;
      companyProvider.currentOrgName = 'SS Group of Companies';

      expect(companyProvider.displayOrgName, equals('SS Group of Companies'));
      expect(companyProvider.displayCompanyName, equals('Global'));
    });

    test('5. Company-level user with active company displays Parent Org / Active Company', () async {
      companyProvider.currentRole = 'User';
      companyProvider.userGlobalRole = 'User';
      companyProvider.isGlobalAdmin = false;

      companyProvider.setAvailableEntities(
        orgs: [
          {'id': 10, 'name': 'SS Group of Companies'},
        ],
        companies: [
          {'id': 102, 'name': 'SS Coir Substrates', 'organisation_id': 10},
        ],
      );

      await companyProvider.setActiveCompany(apiService, {
        'id': 102,
        'name': 'SS Coir Substrates',
        'organisation_id': 10,
        'role': 'Staff',
        'permissions': ['sales.read'],
      });

      expect(companyProvider.displayOrgName, equals('SS Group of Companies'));
      expect(companyProvider.displayCompanyName, equals('SS Coir Substrates'));
    });

    test('6. User switches from Company A to Company B -> labels update immediately', () async {
      companyProvider.setAvailableEntities(
        orgs: [
          {'id': 10, 'name': 'SS Group of Companies'},
        ],
        companies: [
          {'id': 101, 'name': 'SS Coir Mills', 'organisation_id': 10},
          {'id': 102, 'name': 'SS Coir Substrates', 'organisation_id': 10},
        ],
      );

      await companyProvider.setActiveCompany(apiService, {
        'id': 101,
        'name': 'SS Coir Mills',
        'organisation_id': 10,
      });
      expect(companyProvider.displayCompanyName, equals('SS Coir Mills'));

      // Switch to Company B
      await companyProvider.setActiveCompany(apiService, {
        'id': 102,
        'name': 'SS Coir Substrates',
        'organisation_id': 10,
      });
      expect(companyProvider.displayCompanyName, equals('SS Coir Substrates'));
      expect(companyProvider.displayOrgName, equals('SS Group of Companies'));
    });

    test('7. Clear active context -> resets to Global / Global for SuperAdmin', () async {
      companyProvider.currentRole = 'SuperAdmin';
      companyProvider.userGlobalRole = 'SuperAdmin';
      companyProvider.isGlobalAdmin = true;

      await companyProvider.setActiveCompany(apiService, {
        'id': 101,
        'name': 'SS Coir Mills',
        'organisation_id': 10,
        'organisation_name': 'SS Group of Companies',
      });
      expect(companyProvider.displayCompanyName, equals('SS Coir Mills'));

      await companyProvider.clearActiveContext(apiService);

      expect(companyProvider.currentCompanyId, isNull);
      expect(companyProvider.currentOrgId, isNull);
      expect(companyProvider.displayOrgName, equals('Global'));
      expect(companyProvider.displayCompanyName, equals('Global'));
    });

    test('8. Missing association does not fabricate SS Coir Mill', () {
      companyProvider.currentRole = 'User';
      companyProvider.userGlobalRole = 'User';
      companyProvider.isGlobalAdmin = false;
      companyProvider.currentCompanyId = null;
      companyProvider.companyName = 'Account Manager';
      companyProvider.currentOrgId = null;
      companyProvider.currentOrgName = null;

      expect(companyProvider.displayOrgName, equals('No Organization'));
      expect(companyProvider.displayCompanyName, equals('No Company'));
    });
  });
}
