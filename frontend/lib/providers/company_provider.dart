import 'package:flutter/material.dart';
import '../services/api_service.dart';

class CompanyProvider extends ChangeNotifier {
  String companyName = "Account Manager";
  String? logoFilename;

  Future<void> fetchCompanyInfo(ApiService api) async {
    final profile = await api.getCompanyProfile();
    if (profile != null) {
      companyName = profile['company_name'] ?? "Account Manager";
      logoFilename = profile['logo_filename'];
      notifyListeners();
    }
  }

  String? getLogoUrl() {
    return logoFilename;
  }
}
