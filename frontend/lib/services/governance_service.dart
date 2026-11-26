import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';

class GovernanceService {
  final ApiService _apiService;

  GovernanceService(this._apiService);

  Future<Map<String, String>> _getHeaders() async {
    await _apiService.initBaseUrl();
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('jwt_token') ?? '';
    final rawCompId = prefs.get('company_id') ?? prefs.get('selected_company_id');
    final cid = rawCompId is int ? rawCompId : int.tryParse(rawCompId?.toString() ?? '');

    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      if (cid != null && cid > 0) 'X-Company-ID': cid.toString(),
    };
  }

  /// Fetches the four-dimensional governance state for a record
  Future<Map<String, dynamic>> getGovernanceStatus(String entityType, int entityId) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.get(
      Uri.parse('$baseUrl/governance/status/$entityType/$entityId'),
      headers: headers,
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to fetch governance status: ${response.body}');
    }
  }

  /// Verifies and seals a record
  Future<Map<String, dynamic>> verifyRecord(String entityType, int entityId) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/verify/$entityType/$entityId'),
      headers: headers,
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Verification failed: ${response.body}');
    }
  }

  /// Verifies and seals multiple records in bulk
  Future<Map<String, dynamic>> verifyBulk({
    required String entityType,
    required List<int> entityIds,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/verify-bulk'),
      headers: headers,
      body: jsonEncode({
        'entity_type': entityType,
        'entity_ids': entityIds,
      }),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Bulk verification failed: ${response.body}');
    }
  }

  /// Requests temporary unlock for a sealed record
  Future<Map<String, dynamic>> requestUnlock({
    required String entityType,
    required int entityId,
    required String reason,
    int durationMinutes = 30,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/unlock/request'),
      headers: headers,
      body: jsonEncode({
        'entity_type': entityType,
        'entity_id': entityId,
        'reason': reason,
        'duration_minutes': durationMinutes,
      }),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Unlock request failed: ${response.body}');
    }
  }

  /// Approves a pending unlock grant
  Future<Map<String, dynamic>> approveUnlock(int grantId) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/unlock/approve'),
      headers: headers,
      body: jsonEncode({
        'grant_id': grantId,
      }),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Unlock approval failed: ${response.body}');
    }
  }

  /// Proposes a financial amendment against a verified/sealed record
  Future<Map<String, dynamic>> proposeAmendment({
    required String entityType,
    required int entityId,
    required Map<String, dynamic> proposedChanges,
    required String reason,
    double amount = 0.0,
    String? operationCode,
    String currency = 'INR',
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/amendments/propose'),
      headers: headers,
      body: jsonEncode({
        'entity_type': entityType,
        'entity_id': entityId,
        'proposed_changes': proposedChanges,
        'reason': reason,
        'amount': amount,
        'operation_code': operationCode,
        'currency': currency,
      }),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Amendment proposal failed: ${response.body}');
    }
  }

  /// Submits independent review for an amendment
  Future<Map<String, dynamic>> reviewAmendment({
    required int amendmentId,
    String? comments,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/amendments/review'),
      headers: headers,
      body: jsonEncode({
        'amendment_id': amendmentId,
        'comments': comments,
      }),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Amendment review failed: ${response.body}');
    }
  }

  /// Approves a financial amendment with optional MFA token
  Future<Map<String, dynamic>> approveAmendment({
    required int amendmentId,
    String? notes,
    int? postingActorId,
    String? mfaToken,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/amendments/approve'),
      headers: headers,
      body: jsonEncode({
        'amendment_id': amendmentId,
        'notes': notes,
        'posting_actor_id': postingActorId,
        'mfa_token': mfaToken,
      }),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Amendment approval failed: ${response.body}');
    }
  }

  /// Rejects a financial amendment
  Future<Map<String, dynamic>> rejectAmendment({
    required int amendmentId,
    required String reason,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/amendments/reject'),
      headers: headers,
      body: jsonEncode({
        'amendment_id': amendmentId,
        'reason': reason,
      }),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Amendment rejection failed: ${response.body}');
    }
  }

  // ===========================================================================
  // CENTRALIZED VERIFICATION POLICY APIs
  // ===========================================================================

  /// Fetches overview KPI cards data
  Future<Map<String, dynamic>> getPoliciesOverview() async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.get(
      Uri.parse('$baseUrl/governance/policies/overview'),
      headers: headers,
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to load overview: ${response.body}');
    }
  }

  /// Fetches canonical module -> section -> process hierarchy
  Future<Map<String, dynamic>> getSectionsAndProcesses() async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.get(
      Uri.parse('$baseUrl/governance/policies/sections-and-processes'),
      headers: headers,
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to load sections & processes: ${response.body}');
    }
  }

  /// Fetches eligible active users that can be verifiers
  Future<List<Map<String, dynamic>>> getEligibleVerifiers() async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.get(
      Uri.parse('$baseUrl/governance/policies/eligible-verifiers'),
      headers: headers,
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final list = data['eligible_verifiers'] as List<dynamic>? ?? [];
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } else {
      throw Exception('Failed to load eligible verifiers: ${response.body}');
    }
  }

  /// Lists verification policies with optional filters
  Future<List<Map<String, dynamic>>> getPolicies({
    String? scopeLevel,
    String? status,
    String? search,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final params = <String, String>{};
    if (scopeLevel != null && scopeLevel.isNotEmpty) params['scope_level'] = scopeLevel;
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (search != null && search.isNotEmpty) params['search'] = search;

    final uri = Uri.parse('$baseUrl/governance/policies').replace(queryParameters: params.isEmpty ? null : params);
    final response = await http.get(uri, headers: headers);
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final list = data['policies'] as List<dynamic>? ?? [];
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } else {
      throw Exception('Failed to load policies: ${response.body}');
    }
  }

  /// Gets single policy detail with verifiers and history
  Future<Map<String, dynamic>> getPolicyDetail(int policyId) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.get(
      Uri.parse('$baseUrl/governance/policies/$policyId'),
      headers: headers,
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to load policy detail: ${response.body}');
    }
  }

  /// Creates a new verification policy
  Future<Map<String, dynamic>> createPolicy(Map<String, dynamic> payload) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/policies'),
      headers: headers,
      body: jsonEncode(payload),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to create policy: ${response.body}');
    }
  }

  /// Updates an existing policy
  Future<Map<String, dynamic>> updatePolicy(int policyId, Map<String, dynamic> payload) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.put(
      Uri.parse('$baseUrl/governance/policies/$policyId'),
      headers: headers,
      body: jsonEncode(payload),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to update policy: ${response.body}');
    }
  }

  /// Toggles policy status between active and inactive
  Future<Map<String, dynamic>> togglePolicyStatus(int policyId) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/policies/$policyId/toggle-status'),
      headers: headers,
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to toggle policy status: ${response.body}');
    }
  }

  static final Map<String, bool> _verificationRequirementCache = {};

  /// Asynchronously checks if verification is required for a section or action.
  Future<bool> isVerificationRequired(
    String entityType, {
    String? processCode,
    String? sectionName,
  }) async {
    final key = '$entityType:${processCode ?? ''}:${sectionName ?? ''}';
    if (_verificationRequirementCache.containsKey(key)) {
      return _verificationRequirementCache[key]!;
    }
    try {
      final res = await resolveEffectivePolicy(entityType, processCode: processCode);
      final req = res['verification_required'] == true;
      _verificationRequirementCache[key] = req;
      return req;
    } catch (_) {
      // Default to false if not configured or offline
      return false;
    }
  }

  /// Synchronous cached check if verification is required.
  /// If not yet cached, triggers background fetch and returns false until resolved.
  bool isVerificationRequiredSync(
    String entityType, {
    String? processCode,
    String? sectionName,
  }) {
    final key = '$entityType:${processCode ?? ''}:${sectionName ?? ''}';
    if (_verificationRequirementCache.containsKey(key)) {
      return _verificationRequirementCache[key]!;
    }
    // Background fetch
    isVerificationRequired(entityType, processCode: processCode, sectionName: sectionName);
    return false;
  }

  /// Invalidate cache when policies are updated in Verification Management
  void invalidatePolicyCache() {
    _verificationRequirementCache.clear();
  }

  /// Fetches authoritative verification module access control rights from backend (Section 7)
  Future<Map<String, dynamic>> getModuleAccess({int? companyId}) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final uri = Uri.parse('$baseUrl/governance/module-access').replace(
      queryParameters: companyId != null ? {'company_id': companyId.toString()} : null,
    );
    try {
      final response = await http.get(uri, headers: headers);
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[GovernanceService] getModuleAccess error: $e');
    }
    return {
      'can_access_verification_management': false,
      'can_access_governance_verification': false,
      'access_tier': 'none',
      'is_system_level': false,
      'is_organisation_level': false,
      'is_assignment_derived': false,
      'assigned_sections': <String>[],
      'assigned_processes': <String>[],
      'assigned_tables': <String>[],
    };
  }

  /// Fetches the set of user IDs actively assigned as authorized verifiers across verification policies
  Future<Set<int>> getAuthorizedVerifierUserIds({int? companyId}) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final uri = Uri.parse('$baseUrl/governance/policies/authorized-verifier-user-ids').replace(
      queryParameters: companyId != null ? {'company_id': companyId.toString()} : null,
    );
    try {
      final response = await http.get(uri, headers: headers);
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final list = data['authorized_verifier_user_ids'] as List<dynamic>? ?? [];
        return list.map((e) => (e as num).toInt()).toSet();
      }
    } catch (e) {
      debugPrint('[GovernanceService] getAuthorizedVerifierUserIds error: $e');
    }
    return <int>{};
  }

  /// Resolves the effective verification policy for a given entity or process
  Future<Map<String, dynamic>> resolveEffectivePolicy(
    String entityType, {
    int? entityId,
    String? processCode,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final params = <String, String>{'entity_type': entityType};
    if (entityId != null) params['entity_id'] = entityId.toString();
    if (processCode != null) params['process_code'] = processCode;

    final uri = Uri.parse('$baseUrl/governance/policies/resolve').replace(queryParameters: params);
    final response = await http.get(uri, headers: headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to resolve effective policy: ${response.body}');
    }
  }

  /// Submits an individual verifier's approval under centralized verification policy
  Future<Map<String, dynamic>> submitVerificationApproval({
    required String entityType,
    required int entityId,
    String decision = 'APPROVED',
    String? notes,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/verify-approval'),
      headers: headers,
      body: jsonEncode({
        'entity_type': entityType,
        'entity_id': entityId,
        'decision': decision,
        if (notes != null) 'notes': notes,
      }),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Verification approval failed: ${response.body}');
    }
  }

  // ===========================================================================
  // CENTRALIZED VERIFICATION HIERARCHY & QUICK SAVE APIs
  // ===========================================================================

  /// Fetches complete hierarchy and active configuration in a single call
  Future<Map<String, dynamic>> getHierarchyConfig() async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.get(
      Uri.parse('$baseUrl/governance/policies/hierarchy-config'),
      headers: headers,
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to load hierarchy config: ${response.body}');
    }
  }

  /// Saves or updates the Global Verification Policy
  Future<Map<String, dynamic>> saveGlobalPolicy({
    required bool isEnabled,
    required List<int> assignedVerifierIds,
    DateTime? startDateTime,
    DateTime? endDateTime,
    bool isInfinite = true,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/policies/save-global'),
      headers: headers,
      body: jsonEncode({
        'is_enabled': isEnabled,
        'assigned_verifier_ids': assignedVerifierIds,
        'start_date_time': startDateTime?.toUtc().toIso8601String(),
        'end_date_time': endDateTime?.toUtc().toIso8601String(),
        'is_infinite': isInfinite,
      }),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to save global policy: ${response.body}');
    }
  }

  /// Saves or updates a Section-level Verification Policy
  Future<Map<String, dynamic>> saveSectionPolicy({
    required String sectionName,
    String? moduleName,
    required bool isEnabled,
    required List<int> assignedVerifierIds,
    DateTime? startDateTime,
    DateTime? endDateTime,
    bool isInfinite = true,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/policies/save-section'),
      headers: headers,
      body: jsonEncode({
        'section_name': sectionName,
        'module_name': moduleName,
        'is_enabled': isEnabled,
        'assigned_verifier_ids': assignedVerifierIds,
        'start_date_time': startDateTime?.toUtc().toIso8601String(),
        'end_date_time': endDateTime?.toUtc().toIso8601String(),
        'is_infinite': isInfinite,
      }),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to save section policy: ${response.body}');
    }
  }

  /// Saves or resets an Individual Process Policy
  /// configMode can be: 'inherited', 'custom_on', 'custom_off'
  Future<Map<String, dynamic>> saveProcessPolicy({
    required String processCode,
    required String sectionName,
    String? moduleName,
    required String configMode,
    List<int> assignedVerifierIds = const [],
    DateTime? startDateTime,
    DateTime? endDateTime,
    bool isInfinite = true,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/policies/save-process'),
      headers: headers,
      body: jsonEncode({
        'process_code': processCode,
        'section_name': sectionName,
        'module_name': moduleName,
        'config_mode': configMode,
        'assigned_verifier_ids': assignedVerifierIds,
        'start_date_time': startDateTime?.toUtc().toIso8601String(),
        'end_date_time': endDateTime?.toUtc().toIso8601String(),
        'is_infinite': isInfinite,
      }),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to save process policy: ${response.body}');
    }
  }

  // ===========================================================================
  // GOVERNANCE DASHBOARD & ACTIVITY APIs
  // ===========================================================================

  /// Fetches live metric cards for Governance Dashboard
  Future<Map<String, dynamic>> getDashboardStats() async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.get(
      Uri.parse('$baseUrl/governance/dashboard'),
      headers: headers,
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to load dashboard stats: ${response.body}');
    }
  }

  /// Fetches governance activity ledger with search and filters
  Future<Map<String, dynamic>> getActivityLedger({
    String? section,
    String? process,
    String? statusFilter,
    String? search,
    int limit = 50,
    int offset = 0,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final params = <String, String>{
      'limit': limit.toString(),
      'offset': offset.toString(),
    };
    if (section != null && section.isNotEmpty) params['section'] = section;
    if (process != null && process.isNotEmpty) params['process'] = process;
    if (statusFilter != null && statusFilter.isNotEmpty) params['status_filter'] = statusFilter;
    if (search != null && search.isNotEmpty) params['search'] = search;

    final uri = Uri.parse('$baseUrl/governance/activity').replace(queryParameters: params);
    final response = await http.get(uri, headers: headers);
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to load activity ledger: ${response.body}');
    }
  }

  /// Single record verification from activity ledger
  Future<Map<String, dynamic>> verifySingleRecord({
    required String targetTable,
    required int targetRecordId,
    String? notes,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/records/verify'),
      headers: headers,
      body: jsonEncode({
        'target_table': targetTable,
        'target_record_id': targetRecordId,
        if (notes != null) 'notes': notes,
      }),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Verification failed: ${response.body}');
    }
  }

  /// Single record rejection from activity ledger
  Future<Map<String, dynamic>> rejectSingleRecord({
    required String targetTable,
    required int targetRecordId,
    required String rejectionReason,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/records/reject'),
      headers: headers,
      body: jsonEncode({
        'target_table': targetTable,
        'target_record_id': targetRecordId,
        'rejection_reason': rejectionReason,
      }),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Rejection failed: ${response.body}');
    }
  }

  // ===========================================================================
  // EDIT & DELETE REQUESTS APIs (Features D & E)
  // ===========================================================================

  /// Submits an Edit or Delete request on a verified record
  Future<Map<String, dynamic>> submitEditDeleteRequest({
    required String targetTable,
    required int targetRecordId,
    required String requestType,
    String? reason,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/requests/submit'),
      headers: headers,
      body: jsonEncode({
        'target_table': targetTable,
        'target_record_id': targetRecordId,
        'request_type': requestType,
        if (reason != null) 'reason': reason,
      }),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to submit request: ${response.body}');
    }
  }

  /// Lists all Edit and Delete requests
  Future<List<Map<String, dynamic>>> getEditDeleteRequests({
    String? status,
    String? requestType,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final params = <String, String>{};
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (requestType != null && requestType.isNotEmpty) params['request_type'] = requestType;

    final uri = Uri.parse('$baseUrl/governance/requests').replace(queryParameters: params.isEmpty ? null : params);
    final response = await http.get(uri, headers: headers);
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final list = data['requests'] as List<dynamic>? ?? [];
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } else {
      throw Exception('Failed to load requests: ${response.body}');
    }
  }

  /// Makes reviewer decision on Edit/Delete request
  /// decision can be: 'ALLOW' or 'REJECT'
  Future<Map<String, dynamic>> decideEditDeleteRequest({
    required int requestId,
    required String decision,
    String? reason,
    int durationMinutes = 30,
  }) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/requests/$requestId/decision'),
      headers: headers,
      body: jsonEncode({
        'request_id': requestId,
        'decision': decision,
        if (reason != null) 'reason': reason,
        'duration_minutes': durationMinutes,
      }),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Decision failed: ${response.body}');
    }
  }

  /// Completes an approved Edit or Delete request
  Future<Map<String, dynamic>> completeEditDeleteRequest(int requestId) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/requests/$requestId/complete'),
      headers: headers,
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Complete request failed: ${response.body}');
    }
  }

  /// Rejects a pending record with mandatory reason
  Future<Map<String, dynamic>> rejectRecord(String entityType, int entityId, String reason) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/reject/$entityType/$entityId'),
      headers: headers,
      body: jsonEncode({'reason': reason}),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      final err = jsonDecode(response.body);
      throw Exception(err['detail'] ?? 'Rejection failed');
    }
  }

  /// Checks server-authoritative eligibility for verification and rejection
  Future<Map<String, dynamic>> checkEligibility(String entityType, int entityId) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.get(
      Uri.parse('$baseUrl/governance/eligibility/$entityType/$entityId'),
      headers: headers,
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      return {'can_verify': false, 'can_reject': false, 'status': 'UNVERIFIED'};
    }
  }

  /// Fetches real active, expired, and revoked unlock grants
  Future<List<Map<String, dynamic>>> getGrants({String? status, String? search}) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final params = <String, String>{};
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (search != null && search.isNotEmpty) params['search'] = search;

    final uri = Uri.parse('$baseUrl/governance/grants').replace(queryParameters: params.isEmpty ? null : params);
    final response = await http.get(uri, headers: headers);
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final list = data['grants'] as List<dynamic>? ?? [];
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } else {
      throw Exception('Failed to load grants: ${response.body}');
    }
  }

  /// Revokes an active unlock grant
  Future<Map<String, dynamic>> revokeGrant(int grantId) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final response = await http.post(
      Uri.parse('$baseUrl/governance/grants/$grantId/revoke'),
      headers: headers,
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to revoke grant: ${response.body}');
    }
  }

  /// Fetches company-wide policy version history
  Future<List<Map<String, dynamic>>> getPolicyHistory({int? policyId, int limit = 50}) async {
    final baseUrl = _apiService.baseUrl;
    final headers = await _getHeaders();
    final params = <String, String>{'limit': limit.toString()};
    if (policyId != null) params['policy_id'] = policyId.toString();

    final uri = Uri.parse('$baseUrl/governance/policies/history').replace(queryParameters: params);
    final response = await http.get(uri, headers: headers);
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final list = data['history'] as List<dynamic>? ?? [];
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } else {
      throw Exception('Failed to load policy history: ${response.body}');
    }
  }
}
