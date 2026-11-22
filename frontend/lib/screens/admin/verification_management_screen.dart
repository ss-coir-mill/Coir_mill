import 'package:flutter/material.dart';
import '../../services/api_service.dart';
import '../../services/governance_service.dart';
import '../../widgets/custom_scaffold.dart';
import '../../widgets/governance_badge.dart';

class VerificationManagementScreen extends StatefulWidget {
  const VerificationManagementScreen({super.key});

  @override
  State<VerificationManagementScreen> createState() =>
      _VerificationManagementScreenState();
}

class _VerificationManagementScreenState
    extends State<VerificationManagementScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final ApiService _apiService = ApiService();
  late GovernanceService _governanceService;

  bool _isLoading = false;

  // Verification Form State
  final _entityTypeController = TextEditingController(text: 'transaction');
  final _entityIdController = TextEditingController();
  Map<String, dynamic>? _searchedStatus;

  // Unlock Request Form State
  final _unlockEntityTypeController = TextEditingController(text: 'transaction');
  final _unlockEntityIdController = TextEditingController();
  final _unlockReasonController = TextEditingController();
  int _unlockDuration = 30;

  // Amendment Form State
  final _amendmentIdController = TextEditingController();
  final _mfaTokenController = TextEditingController();
  final _reviewCommentsController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _governanceService = GovernanceService(_apiService);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _entityTypeController.dispose();
    _entityIdController.dispose();
    _unlockEntityTypeController.dispose();
    _unlockEntityIdController.dispose();
    _unlockReasonController.dispose();
    _amendmentIdController.dispose();
    _mfaTokenController.dispose();
    _reviewCommentsController.dispose();
    super.dispose();
  }

  RecordLockState _resolveRecordState(Map<String, dynamic> status) {
    if (status['is_unlocked'] == true) {
      return RecordLockState.unlocked;
    }
    if (status['is_verified'] == true || status['is_locked'] == true) {
      return RecordLockState.verified;
    }
    return RecordLockState.unverified;
  }

  Future<void> _fetchRecordStatus() async {
    final entityType = _entityTypeController.text.trim();
    final entityId = int.tryParse(_entityIdController.text.trim());
    if (entityId == null) {
      _showMessage('Please enter a valid numeric Entity ID', isError: true);
      return;
    }

    setState(() => _isLoading = true);
    try {
      final res = await _governanceService.getGovernanceStatus(entityType, entityId);
      setState(() {
        _searchedStatus = res;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Error fetching record status: $e', isError: true);
    }
  }

  Future<void> _verifyCurrentRecord() async {
    final entityType = _entityTypeController.text.trim();
    final entityId = int.tryParse(_entityIdController.text.trim());
    if (entityId == null) return;

    setState(() => _isLoading = true);
    try {
      await _governanceService.verifyRecord(entityType, entityId);
      _showMessage('Record #$entityId successfully verified and sealed!');
      await _fetchRecordStatus();
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Verification failed: $e', isError: true);
    }
  }

  Future<void> _requestUnlock() async {
    final entityType = _unlockEntityTypeController.text.trim();
    final entityId = int.tryParse(_unlockEntityIdController.text.trim());
    final reason = _unlockReasonController.text.trim();

    if (entityId == null || reason.isEmpty) {
      _showMessage('Please fill all required fields', isError: true);
      return;
    }

    setState(() => _isLoading = true);
    try {
      final res = await _governanceService.requestUnlock(
        entityType: entityType,
        entityId: entityId,
        reason: reason,
        durationMinutes: _unlockDuration,
      );
      _showMessage('Unlock requested successfully! Grant ID: ${res['grant_id'] ?? res['id']}');
      _unlockReasonController.clear();
      setState(() => _isLoading = false);
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Unlock request failed: $e', isError: true);
    }
  }

  Future<void> _approveAmendmentDialog() async {
    final amendmentId = int.tryParse(_amendmentIdController.text.trim());
    if (amendmentId == null) {
      _showMessage('Please enter a valid Amendment ID', isError: true);
      return;
    }

    String? mfaCode;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Amendment Approval'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Approve Financial Amendment #$amendmentId?'),
            const SizedBox(height: 12),
            const Text(
              'If this is a Tier 3 amendment (> ₹50,000), enter your 6-digit TOTP MFA Code:',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _mfaTokenController,
              keyboardType: TextInputType.number,
              maxLength: 6,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: 'MFA TOTP Code (Optional for Tier 1/2)',
                prefixIcon: Icon(Icons.security),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              mfaCode = _mfaTokenController.text.trim();
              Navigator.pop(ctx);
            },
            child: const Text('Approve'),
          ),
        ],
      ),
    );

    setState(() => _isLoading = true);
    try {
      await _governanceService.approveAmendment(
        amendmentId: amendmentId,
        mfaToken: mfaCode?.isNotEmpty == true ? mfaCode : null,
      );
      _showMessage('Amendment #$amendmentId approved successfully!');
      _amendmentIdController.clear();
      _mfaTokenController.clear();
      setState(() => _isLoading = false);
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Amendment approval failed: $e', isError: true);
    }
  }

  void _showMessage(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CustomScaffold(
      title: 'Governance & Verification Center',
      body: Column(
        children: [
          TabBar(
            controller: _tabController,
            labelColor: Theme.of(context).primaryColor,
            unselectedLabelColor: Colors.grey,
            tabs: const [
              Tab(icon: Icon(Icons.verified_user), text: 'Record Sealing'),
              Tab(icon: Icon(Icons.lock_open), text: 'Unlock Requests'),
              Tab(icon: Icon(Icons.rate_review), text: 'Financial Amendments'),
            ],
          ),
          if (_isLoading) const LinearProgressIndicator(),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildVerificationTab(),
                _buildUnlockTab(),
                _buildAmendmentTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVerificationTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Query & Seal Business Record',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<String>(
                          value: _entityTypeController.text,
                          decoration: const InputDecoration(
                            labelText: 'Entity Type',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'transaction', child: Text('Transaction')),
                            DropdownMenuItem(value: 'sales_bill', child: Text('Sales Bill')),
                            DropdownMenuItem(value: 'purchase_bill', child: Text('Purchase Bill')),
                            DropdownMenuItem(value: 'asset', child: Text('Asset')),
                            DropdownMenuItem(value: 'vendor', child: Text('Vendor')),
                          ],
                          onChanged: (val) {
                            if (val != null) setState(() => _entityTypeController.text = val);
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _entityIdController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Entity Record ID',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton.icon(
                        onPressed: _isLoading ? null : _fetchRecordStatus,
                        icon: const Icon(Icons.search),
                        label: const Text('Lookup'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_searchedStatus != null) ...[
            Card(
              elevation: 3,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Record: ${_entityTypeController.text.toUpperCase()} #${_entityIdController.text}',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        GovernanceStatusBadge(
                          state: _resolveRecordState(_searchedStatus!),
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    Text('Verification Status: ${_searchedStatus!['is_verified'] == true ? "VERIFIED & SEALED" : "UNVERIFIED"}'),
                    Text('Immutable Lock: ${_searchedStatus!['is_locked'] == true ? "ACTIVE (LOCKED)" : "OPEN"}'),
                    Text('Temporary Unlock Grant: ${_searchedStatus!['is_unlocked'] == true ? "ACTIVE" : "NONE"}'),
                    if (_searchedStatus!['verified_by'] != null)
                      Text('Verified By User ID: ${_searchedStatus!['verified_by']}'),
                    if (_searchedStatus!['verified_at'] != null)
                      Text('Verified At: ${_searchedStatus!['verified_at']}'),
                    const SizedBox(height: 16),
                    if (_searchedStatus!['is_verified'] != true)
                      ElevatedButton.icon(
                        onPressed: _isLoading ? null : _verifyCurrentRecord,
                        icon: const Icon(Icons.verified),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.indigo,
                          foregroundColor: Colors.white,
                        ),
                        label: const Text('Verify and Seal Record Now'),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildUnlockTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Card(
        elevation: 2,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Request Temporary Record Unlock',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Submits a time-bounded unlock request requiring authorized approval with Separation of Duties.',
                style: TextStyle(color: Colors.grey),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                value: _unlockEntityTypeController.text,
                decoration: const InputDecoration(
                  labelText: 'Entity Type',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'transaction', child: Text('Transaction')),
                  DropdownMenuItem(value: 'sales_bill', child: Text('Sales Bill')),
                  DropdownMenuItem(value: 'purchase_bill', child: Text('Purchase Bill')),
                  DropdownMenuItem(value: 'asset', child: Text('Asset')),
                ],
                onChanged: (val) {
                  if (val != null) setState(() => _unlockEntityTypeController.text = val);
                },
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _unlockEntityIdController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Entity ID',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _unlockReasonController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Justification / Business Reason',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                value: _unlockDuration,
                decoration: const InputDecoration(
                  labelText: 'Requested Unlock Duration',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 15, child: Text('15 Minutes')),
                  DropdownMenuItem(value: 30, child: Text('30 Minutes (Standard)')),
                  DropdownMenuItem(value: 60, child: Text('60 Minutes')),
                ],
                onChanged: (val) {
                  if (val != null) setState(() => _unlockDuration = val);
                },
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: _isLoading ? null : _requestUnlock,
                icon: const Icon(Icons.lock_open),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.amber.shade800,
                  foregroundColor: Colors.white,
                ),
                label: const Text('Submit Unlock Request'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAmendmentTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Card(
        elevation: 2,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Financial Amendment Review & Authorization',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Tiered amendment approval with Separation of Duties. Tier 3 (> ₹50,000) strictly enforces RFC 6238 TOTP MFA.',
                style: TextStyle(color: Colors.grey),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _amendmentIdController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Amendment ID to Review / Approve',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.tag),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _reviewCommentsController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Review Notes / Audit Comments',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.notes),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  ElevatedButton.icon(
                    onPressed: _isLoading ? null : _approveAmendmentDialog,
                    icon: const Icon(Icons.check_circle),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green.shade700,
                      foregroundColor: Colors.white,
                    ),
                    label: const Text('Review & Approve'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: _isLoading
                        ? null
                        : () async {
                            final amendmentId = int.tryParse(_amendmentIdController.text.trim());
                            if (amendmentId == null) {
                              _showMessage('Please enter an Amendment ID', isError: true);
                              return;
                            }
                            setState(() => _isLoading = true);
                            try {
                              await _governanceService.rejectAmendment(
                                amendmentId: amendmentId,
                                reason: _reviewCommentsController.text.trim().isNotEmpty
                                    ? _reviewCommentsController.text.trim()
                                    : 'Rejected during management review',
                              );
                              _showMessage('Amendment #$amendmentId rejected.');
                              _amendmentIdController.clear();
                              setState(() => _isLoading = false);
                            } catch (e) {
                              setState(() => _isLoading = false);
                              _showMessage('Rejection failed: $e', isError: true);
                            }
                          },
                    icon: const Icon(Icons.cancel, color: Colors.red),
                    label: const Text('Reject', style: TextStyle(color: Colors.red)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
