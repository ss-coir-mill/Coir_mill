import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';

class GovernanceService {
  final ApiService _apiService;

  GovernanceService(this._apiService);

  Future<Map<String, String>> _getHeaders() async {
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
}
