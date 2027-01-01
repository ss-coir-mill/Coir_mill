import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import 'daily_ledger_screen.dart';
import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/form_validation_helper.dart';

class FinancialPeriodLedgerScreen extends StatefulWidget {
  final String initialEntityType;
  final int? initialEntityId;
  final String? screenTitle;

  const FinancialPeriodLedgerScreen({
    super.key,
    this.initialEntityType = 'payment_account',
    this.initialEntityId,
    this.screenTitle,
  });

  @override
  State<FinancialPeriodLedgerScreen> createState() =>
      _FinancialPeriodLedgerScreenState();
}

class _FinancialPeriodLedgerScreenState
    extends State<FinancialPeriodLedgerScreen> {
  static const List<Map<String, dynamic>> _categories = [
    {
      'key': 'employee_advance',
      'label': 'Employee Advance',
      'icon': Icons.badge_outlined,
      'inc': 'Advances Given',
      'dec': 'Recoveries',
    },
    {
      'key': 'client',
      'label': 'Clients',
      'icon': Icons.people_alt_outlined,
      'inc': 'Sales / Debits',
      'dec': 'Receipts / Credits',
    },
    {
      'key': 'vendor',
      'label': 'Vendors',
      'icon': Icons.storefront_outlined,
      'inc': 'Purchases / Credits',
      'dec': 'Payments / Debits',
    },
    {
      'key': 'other_party',
      'label': 'Other Parties',
      'icon': Icons.handshake_outlined,
      'inc': 'Debits / Given',
      'dec': 'Credits / Received',
    },
    {
      'key': 'payment_account',
      'label': 'Payment Accounts',
      'icon': Icons.account_balance_wallet_outlined,
      'inc': 'Receipts (Credit)',
      'dec': 'Payments (Debit)',
    },
  ];

  List<Map<String, dynamic>> _periods = [];
  int? _selectedPeriodId;
  int? _effectiveCompanyId;
  List<Map<String, dynamic>> _selectableCompanies = [];
  late String _entityType;
  String? _fromDateIso;
  String? _toDateIso;
  String _searchQuery = '';
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  bool _openedInitialEntity = false;

  @override
  void initState() {
    super.initState();
    _entityType = _categories.any((c) => c['key'] == widget.initialEntityType)
        ? widget.initialEntityType
        : 'payment_account';
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadPeriodsAndBalances());
  }

  Map<String, dynamic>? get _activePeriod {
    for (final p in _periods) {
      if (p['id'] == _selectedPeriodId) return p;
    }
    return _periods.isNotEmpty ? _periods.first : null;
  }

  Map<String, dynamic> get _catMeta => _categories.firstWhere(
        (c) => c['key'] == _entityType,
        orElse: () => _categories.last,
      );

  bool _can(String perm, [String? altModule, String? altAction]) {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (cp.isSuperAdmin) return true;
    final parts = perm.split('.');
    final mod = parts.length > 1 ? parts.sublist(0, parts.length - 1).join('.') : perm;
    final act = parts.length > 1 ? parts.last : 'view';
    if (cp.hasPermission(mod, act)) return true;
    if (altModule != null && altAction != null) {
      return cp.hasPermission(altModule, altAction);
    }
    return false;
  }

  Future<void> _ensureTargetCompany({bool forceFetch = false}) async {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);
    if (cp.currentCompanyId != null && cp.currentCompanyId! > 0) {
      _effectiveCompanyId = cp.currentCompanyId;
      _selectableCompanies = cp.availableCompanies;
      return;
    }
    var list = List<Map<String, dynamic>>.from(cp.availableCompanies);
    if (cp.currentOrgId != null && cp.currentOrgId! > 0) {
      list = list.where((c) {
        final orgId = c['organization_id'] ?? c['organisation_id'];
        return orgId == null || orgId == cp.currentOrgId;
      }).toList();
    }
    if (list.isEmpty || forceFetch) {
      try {
        final fetched = await api.fetchCompanies(organisationId: cp.currentOrgId);
        if (fetched.isNotEmpty) {
          list = fetched;
        }
      } catch (_) {}
    }
    final activeList = list.where((c) {
      final isActive = c['is_active'];
      final st = (c['status'] ?? 'Active').toString();
      return (isActive == null || isActive == true || isActive == 1) &&
          st != 'Inactive' &&
          st != 'Suspended';
    }).toList();
    _selectableCompanies = activeList.isNotEmpty ? activeList : list;
    if (_effectiveCompanyId == null ||
        !_selectableCompanies.any((c) => c['id'] == _effectiveCompanyId)) {
      if (_selectableCompanies.isNotEmpty) {
        final raw = _selectableCompanies.first['id'];
        _effectiveCompanyId = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
      }
    }
  }

  Future<void> _loadPeriodsAndBalances({int? preferredPeriodId}) async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _ensureTargetCompany();
      final api = Provider.of<ApiService>(context, listen: false);
      final periods = await api.getFinancialPeriods(companyId: _effectiveCompanyId);
      int? targetId = preferredPeriodId ?? _selectedPeriodId;
      if (targetId == null || !periods.any((p) => p['id'] == targetId)) {
        final open = periods.where((p) => (p['status'] ?? 'Open') == 'Open').toList();
        targetId = open.isNotEmpty
            ? open.last['id'] as int
            : (periods.isNotEmpty ? periods.last['id'] as int : null);
      }
      if (!mounted) return;
      setState(() {
        _periods = periods;
        _selectedPeriodId = targetId;
      });
      await _loadBalances();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadBalances() async {
    final pid = _selectedPeriodId;
    if (pid == null) {
      if (mounted) {
        setState(() {
          _items = [];
          _loading = false;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final data = await api.getPeriodBalances(
        periodId: pid,
        entityType: _entityType,
        fromDate: _fromDateIso,
        toDate: _toDateIso,
        companyId: _effectiveCompanyId,
      );
      final rawItems = (data['items'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (!mounted) return;
      setState(() {
        _items = rawItems;
        _loading = false;
      });
      if (!_openedInitialEntity && widget.initialEntityId != null) {
        _openedInitialEntity = true;
        final match = rawItems.where((r) => r['entity_id'] == widget.initialEntityId).toList();
        if (match.isNotEmpty && mounted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _showEntityLedgerDialog(match.first);
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  Future<void> _showCreatePeriodDialog() async {
    await _ensureTargetCompany();
    if (!mounted) return;
    final api = Provider.of<ApiService>(context, listen: false);
    Map<String, dynamic> suggestion = {
      'name': 'FY 2026-27',
      'start_date': '2026-04-01',
      'end_date': '2027-03-31',
      'fy_start_month': 4,
    };
    try {
      suggestion = await api.getSuggestedFinancialPeriod(companyId: _effectiveCompanyId);
    } catch (_) {}

    if (!mounted) return;
    final coordinator = FormValidationCoordinator();
    final nameCtrl = TextEditingController(text: (suggestion['name'] ?? '').toString());
    final notesCtrl = TextEditingController();
    String startIso = (suggestion['start_date'] ?? '2026-04-01').toString();
    String endIso = (suggestion['end_date'] ?? '2027-03-31').toString();
    int fyMonth = (suggestion['fy_start_month'] as int?) ?? 4;
    bool autoCarryForward = true;
    bool submitting = false;
    String? errMsg;

    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: const Text('Create Financial Period'),
            content: SingleChildScrollView(
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: coordinator),
                    if (errMsg != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(errMsg!, style: TextStyle(color: Colors.red.shade700, fontSize: 12)),
                      ),
                    TextFormField(
                      controller: nameCtrl,
                      decoration: appInputDecoration(
                        label: 'Period Name',
                        required: true,
                        hintText: 'e.g. FY 2026-27',
                      ),
                      validator: (v) => AppValidators.requiredText(v, 'Period Name'),
                    ),
                    const SizedBox(height: 12),
                    AppStandardDropdown<int>(
                      value: fyMonth,
                      items: const [4, 1, 7, 10],
                      labelText: 'Financial Year Start Month',
                      hintText: 'Select Financial Year Start Month',
                      isRequired: true,
                      enableSearch: false,
                      itemLabel: (m) {
                        switch (m) {
                          case 1:
                            return 'January – December (Calendar)';
                          case 7:
                            return 'July – June';
                          case 10:
                            return 'October – September';
                          default:
                            return 'April – March (India FY)';
                        }
                      },
                      onChanged: (val) async {
                        if (val == null) return;
                        try {
                          final s = await api.getSuggestedFinancialPeriod(
                            fyStartMonth: val,
                            companyId: _effectiveCompanyId,
                          );
                          setDlg(() {
                            fyMonth = val;
                            nameCtrl.text = (s['name'] ?? nameCtrl.text).toString();
                            startIso = (s['start_date'] ?? startIso).toString();
                            endIso = (s['end_date'] ?? endIso).toString();
                          });
                          coordinator.onFormChanged();
                        } catch (_) {
                          setDlg(() => fyMonth = val);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    FormField<String>(
                      initialValue: endIso,
                      validator: (_) {
                        final s = DateTime.tryParse(startIso);
                        final e = DateTime.tryParse(endIso);
                        if (s == null || e == null) return 'Select valid Start and End dates';
                        if (e.isBefore(s)) return 'End Date cannot be earlier than Start Date';
                        return null;
                      },
                      builder: (state) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  icon: const Icon(Icons.date_range, size: 16),
                                  label: Text('Start: ${FormatService.formatDate(startIso)}'),
                                  onPressed: () async {
                                    final picked = await showDatePicker(
                                      context: ctx,
                                      initialDate: DateTime.tryParse(startIso) ?? DateTime.now(),
                                      firstDate: DateTime(2000),
                                      lastDate: DateTime(2100),
                                    );
                                    if (picked != null) {
                                      setDlg(() => startIso = FormatService.toIsoDate(picked));
                                      state.didChange(endIso);
                                      coordinator.onFormChanged();
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  icon: const Icon(Icons.event, size: 16),
                                  label: Text('End: ${FormatService.formatDate(endIso)}'),
                                  onPressed: () async {
                                    final picked = await showDatePicker(
                                      context: ctx,
                                      initialDate: DateTime.tryParse(endIso) ?? DateTime.now(),
                                      firstDate: DateTime(2000),
                                      lastDate: DateTime(2100),
                                    );
                                    if (picked != null) {
                                      setDlg(() => endIso = FormatService.toIsoDate(picked));
                                      state.didChange(endIso);
                                      coordinator.onFormChanged();
                                    }
                                  },
                                ),
                              ),
                            ],
                          ),
                          if (state.hasError)
                            Padding(
                              padding: const EdgeInsets.only(top: 6, left: 4),
                              child: Text(
                                state.errorText!,
                                style: TextStyle(color: Theme.of(ctx).colorScheme.error, fontSize: 12),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: notesCtrl,
                      decoration: appInputDecoration(
                        label: 'Notes / Reference',
                        hintText: 'Optional reference or period notes',
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (_periods.isNotEmpty)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: autoCarryForward,
                        title: const Text('Carry forward closing balances from previous period', style: TextStyle(fontSize: 13)),
                        onChanged: (v) => setDlg(() => autoCarryForward = v ?? true),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: submitting ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: submitting
                    ? null
                    : () async {
                        if (!await coordinator.validateAndFocus()) {
                          setDlg(() {});
                          return;
                        }
                        setDlg(() {
                          submitting = true;
                          errMsg = null;
                        });
                        try {
                          final created = await api.createFinancialPeriod(
                            name: nameCtrl.text.trim(),
                            startDate: startIso,
                            endDate: endIso,
                            fyStartMonth: fyMonth,
                            notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                            autoCarryForward: autoCarryForward,
                            companyId: _effectiveCompanyId,
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          await _loadPeriodsAndBalances(preferredPeriodId: created['id'] as int?);
                        } catch (e) {
                          setDlg(() {
                            submitting = false;
                            errMsg = e.toString().replaceFirst('Exception: ', '');
                          });
                        }
                      },
                child: submitting
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Create Period'),
              ),
            ],
          ),
        ),
      );
    } finally {
      coordinator.dispose();
      nameCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  Future<void> _showOpeningBalanceDialog(Map<String, dynamic> row) async {
    final period = _activePeriod;
    if (period == null) return;
    final bool isInitial = period['is_initial'] == true;
    final bool allowAdjustment = !isInitial;
    final coordinator = FormValidationCoordinator();
    final existingOpening = (row['opening_balance'] as num?)?.toDouble();
    final hasOpeningEntry = row['opening_balance'] != null &&
        (existingOpening != 0.0 ||
            (row['opening_reference']?.toString().trim().isNotEmpty ?? false) ||
            (row['opening_remarks']?.toString().trim().isNotEmpty ?? false));
    final amtCtrl = TextEditingController(
      text: hasOpeningEntry && existingOpening != null ? existingOpening.toStringAsFixed(2) : '',
    );
    final refCtrl = TextEditingController(text: (row['opening_reference'] ?? '').toString());
    final remCtrl = TextEditingController(text: (row['opening_remarks'] ?? '').toString());
    final reasonCtrl = TextEditingController();
    String direction = (row['opening_direction'] ?? (_entityType == 'vendor' ? 'credit' : 'debit')).toString();
    String openDateIso = (row['opening_date'] ?? period['start_date'] ?? '').toString();
    bool saving = false;
    String? errMsg;

    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(allowAdjustment ? 'Adjust Opening Balance' : 'Set Opening Balance'),
            content: SingleChildScrollView(
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${row['entity_name']} • ${period['name']}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    const AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: coordinator),
                    if (errMsg != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(errMsg!, style: TextStyle(color: Colors.red.shade700, fontSize: 12)),
                      ),
                    TextFormField(
                      controller: amtCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: appInputDecoration(
                        label: 'Opening Balance (${FormatService.currencySymbol})',
                        required: true,
                        hintText: 'Enter opening balance',
                      ),
                      validator: (v) => AppValidators.numberField(
                        v,
                        'Opening Balance',
                        required: true,
                        allowZero: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    AppStandardDropdown<String>(
                      value: direction,
                      items: const ['debit', 'credit'],
                      labelText: 'Balance Direction',
                      hintText: 'Select Balance Direction',
                      isRequired: true,
                      enableSearch: false,
                      itemLabel: (d) {
                        if (d == 'debit') {
                          return _entityType == 'vendor'
                              ? 'Debit (Vendor Advance / Receivable)'
                              : (_entityType == 'client'
                                  ? 'Debit (Receivable from Client)'
                                  : (_entityType == 'employee_advance'
                                      ? 'Debit (Advance Recoverable)'
                                      : (_entityType == 'other_party'
                                          ? 'Debit (Receivable from Party)'
                                          : 'Debit (Available Balance)')));
                        }
                        return _entityType == 'vendor'
                            ? 'Credit (Payable to Vendor)'
                            : (_entityType == 'client'
                                ? 'Credit (Client Advance / Payable)'
                                : (_entityType == 'employee_advance'
                                    ? 'Credit (Owed to Employee)'
                                    : (_entityType == 'other_party'
                                        ? 'Credit (Payable to Party)'
                                        : 'Credit (Overdrawn / Negative)')));
                      },
                      validator: (v) => AppValidators.requiredDropdown(v, 'Balance Direction'),
                      onChanged: (v) {
                        if (v != null) {
                          setDlg(() => direction = v);
                          coordinator.onFormChanged();
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.calendar_today, size: 16),
                      label: Text('Opening Date: ${FormatService.formatDate(openDateIso)}'),
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: DateTime.tryParse(openDateIso) ?? DateTime.now(),
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (picked != null) {
                          setDlg(() => openDateIso = FormatService.toIsoDate(picked));
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: refCtrl,
                      decoration: appInputDecoration(
                        label: 'Reference',
                        hintText: 'Optional voucher or opening reference',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: remCtrl,
                      decoration: appInputDecoration(
                        label: 'Remarks',
                        hintText: 'Optional remarks',
                      ),
                    ),
                    if (allowAdjustment) ...[
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: reasonCtrl,
                        decoration: appInputDecoration(
                          label: 'Adjustment Reason',
                          required: true,
                          hintText: 'Required reason for audit trail',
                        ),
                        validator: (v) => AppValidators.requiredText(v, 'Adjustment Reason'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (!await coordinator.validateAndFocus()) {
                          setDlg(() {});
                          return;
                        }
                        final parsed = double.parse(amtCtrl.text.trim());
                        setDlg(() {
                          saving = true;
                          errMsg = null;
                        });
                        try {
                          final api = Provider.of<ApiService>(context, listen: false);
                          await api.upsertPeriodOpeningBalance(
                            periodId: period['id'] as int,
                            entityType: _entityType,
                            entityId: row['entity_id'] as int,
                            openingBalance: parsed,
                            balanceDirection: direction,
                            openingDate: openDateIso,
                            reference: refCtrl.text.trim(),
                            remarks: remCtrl.text.trim(),
                            reason: reasonCtrl.text.trim().isNotEmpty ? reasonCtrl.text.trim() : null,
                            allowAdjustment: allowAdjustment,
                            companyId: _effectiveCompanyId,
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          await _loadBalances();
                        } catch (e) {
                          setDlg(() {
                            saving = false;
                            errMsg = e.toString().replaceFirst('Exception: ', '');
                          });
                        }
                      },
                child: saving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Save Opening Balance'),
              ),
            ],
          ),
        ),
      );
    } finally {
      coordinator.dispose();
      amtCtrl.dispose();
      refCtrl.dispose();
      remCtrl.dispose();
      reasonCtrl.dispose();
    }
  }

  Future<void> _closeCurrentPeriod() async {
    final period = _activePeriod;
    if (period == null) return;
    bool createNext = true;
    final nextNameCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Close "${period['name']}" & Carry Forward'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Closing this financial period will lock its transactions and automatically carry forward Closing Balances across Employee Advance, Clients, Vendors, Other Parties, and Payment Accounts into the next period.',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 10),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: createNext,
                  title: const Text('Create next financial period automatically if missing', style: TextStyle(fontSize: 13)),
                  onChanged: (v) => setDlg(() => createNext = v ?? true),
                ),
                if (createNext)
                  TextField(
                    controller: nextNameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Next Period Name (leave blank for auto)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.deepOrange),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Close & Carry Forward', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final res = await api.closeFinancialPeriod(
        period['id'] as int,
        createNextPeriod: createNext,
        nextPeriodName: nextNameCtrl.text.trim(),
        companyId: _effectiveCompanyId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Closed ${period['name']} (${res['carried_forward_count'] ?? 0} balances carried forward).'),
          backgroundColor: Colors.green.shade700,
        ),
      );
      await _loadPeriodsAndBalances(preferredPeriodId: period['id'] as int);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red.shade700),
        );
      }
    }
  }

  Future<void> _reopenCurrentPeriod() async {
    final period = _activePeriod;
    if (period == null) return;
    final coordinator = FormValidationCoordinator();
    final reasonCtrl = TextEditingController();
    bool? ok;
    try {
      ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text('Reopen "${period['name']}"'),
            content: SingleChildScrollView(
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Reopening allows authorized corrections and updates downstream period carry-forwards cleanly.'),
                    const SizedBox(height: 8),
                    const AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: coordinator),
                    TextFormField(
                      controller: reasonCtrl,
                      decoration: appInputDecoration(
                        label: 'Reason for Reopening',
                        required: true,
                        hintText: 'Enter reason for reopening period',
                      ),
                      validator: (v) => AppValidators.requiredText(v, 'Reason for Reopening'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  if (!await coordinator.validateAndFocus()) {
                    setDlg(() {});
                    return;
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
                child: const Text('Reopen Period'),
              ),
            ],
          ),
        ),
      );
    } finally {
      coordinator.dispose();
    }
    if (ok != true || !mounted) {
      reasonCtrl.dispose();
      return;
    }
    final reasonText = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      await api.reopenFinancialPeriod(
        period['id'] as int,
        reason: reasonText,
        companyId: _effectiveCompanyId,
      );
      if (!mounted) return;
      await _loadPeriodsAndBalances(preferredPeriodId: period['id'] as int);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red.shade700),
        );
      }
    }
  }

  Future<void> _importAccountOpenings() async {
    final period = _activePeriod;
    if (period == null) return;
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final res = await api.importAccountOpeningBalances(
        period['id'] as int,
        companyId: _effectiveCompanyId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Imported ${res['imported_count'] ?? 0} Payment Account opening balance(s).')),
      );
      await _loadBalances();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red.shade700),
        );
      }
    }
  }

  Future<void> _printEntityStatement(Map<String, dynamic> detail) async {
    final st = Map<String, dynamic>.from(detail['statement'] as Map);
    final period = Map<String, dynamic>.from(detail['period'] as Map);
    final txns = (st['transactions'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final sym = FormatService.pdfCurrencySymbol;

    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        build: (context) => [
          pw.Text('Trakly Financial Period Ledger Statement', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 4),
          pw.Text('${st['entity_name']} (${_catMeta['label']})  |  Period: ${period['name']} (${FormatService.formatDate(st['from_date'])} to ${FormatService.formatDate(st['to_date'])})'),
          pw.SizedBox(height: 8),
          pw.Container(
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400)),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('Opening: $sym${((st['opening_balance'] as num?) ?? 0).toStringAsFixed(2)} (${st['opening_direction_label']})', style: const pw.TextStyle(fontSize: 9)),
                pw.Text('${_catMeta['inc']}: $sym${((st['total_increases'] as num?) ?? 0).toStringAsFixed(2)}', style: const pw.TextStyle(fontSize: 9)),
                pw.Text('${_catMeta['dec']}: $sym${((st['total_decreases'] as num?) ?? 0).toStringAsFixed(2)}', style: const pw.TextStyle(fontSize: 9)),
                pw.Text('Closing: $sym${((st['closing_balance'] as num?) ?? 0).toStringAsFixed(2)} (${st['closing_direction_label']})', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headers: ['Date', 'Ref', 'Module', 'Description', 'Increase', 'Decrease', 'Balance'],
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8),
            cellStyle: const pw.TextStyle(fontSize: 8),
            data: txns
                .map((t) => [
                      FormatService.formatDate(t['date']),
                      (t['reference'] ?? '-').toString(),
                      (t['source_module'] ?? '-').toString(),
                      (t['description'] ?? '-').toString(),
                      '$sym${((t['increase'] as num?) ?? 0).toStringAsFixed(2)}',
                      '$sym${((t['decrease'] as num?) ?? 0).toStringAsFixed(2)}',
                      '$sym${((t['running_balance'] as num?) ?? 0).toStringAsFixed(2)} ${t['running_direction_label'] ?? ''}',
                    ])
                .toList(),
          ),
        ],
      ),
    );
    await Printing.layoutPdf(onLayout: (_) async => doc.save());
  }

  Future<void> _showEntityLedgerDialog(Map<String, dynamic> row) async {
    final pid = _selectedPeriodId;
    if (pid == null) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => FutureBuilder<Map<String, dynamic>>(
        future: Provider.of<ApiService>(context, listen: false).getEntityPeriodLedger(
          periodId: pid,
          entityType: _entityType,
          entityId: row['entity_id'] as int,
          fromDate: _fromDateIso,
          toDate: _toDateIso,
          companyId: _effectiveCompanyId,
        ),
        builder: (ctx, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const AlertDialog(
              content: SizedBox(height: 120, child: Center(child: CircularProgressIndicator())),
            );
          }
          if (snap.hasError || !snap.hasData) {
            return AlertDialog(
              title: Text('${row['entity_name']} Ledger'),
              content: Text('Failed to load ledger: ${snap.error}'),
              actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
            );
          }
          final detail = snap.data!;
          final st = Map<String, dynamic>.from(detail['statement'] as Map);
          final txns = (st['transactions'] as List<dynamic>? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList()
              .reversed
              .toList();
          final audits = (detail['opening_audits'] as List<dynamic>? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();

          return AlertDialog(
            title: Row(
              children: [
                Expanded(
                  child: Text('${st['entity_name']} — ${_catMeta['label']} Ledger', style: const TextStyle(fontSize: 16)),
                ),
                IconButton(
                  tooltip: 'Print / Export PDF Statement',
                  icon: const Icon(Icons.print_outlined),
                  onPressed: () => _printEntityStatement(detail),
                ),
              ],
            ),
            content: SizedBox(
              width: (MediaQuery.sizeOf(context).width * 0.92).clamp(280.0, 720.0),
              height: (MediaQuery.sizeOf(context).height * 0.68).clamp(260.0, 560.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _statPill('Opening', '${FormatService.formatCurrency((st['opening_balance'] as num?)?.toDouble() ?? 0.0)} • ${st['opening_direction_label']}', Colors.blue),
                      _statPill(_catMeta['inc'].toString(), FormatService.formatCurrency((st['total_increases'] as num?)?.toDouble() ?? 0.0), Colors.teal),
                      _statPill(_catMeta['dec'].toString(), FormatService.formatCurrency((st['total_decreases'] as num?)?.toDouble() ?? 0.0), Colors.orange),
                      _statPill('Closing / As-Of (${FormatService.formatDate(st['as_of_date'])})', '${FormatService.formatCurrency((st['closing_balance'] as num?)?.toDouble() ?? 0.0)} • ${st['closing_direction_label']}', Colors.indigo),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: txns.isEmpty
                        ? const Center(child: Text('No posted transactions in this date range.'))
                        : ListView.separated(
                            itemCount: txns.length,
                            separatorBuilder: (_, _) => const Divider(height: 1),
                            itemBuilder: (_, i) {
                              final t = txns[i];
                              final inc = (t['increase'] as num?)?.toDouble() ?? 0.0;
                              final dec = (t['decrease'] as num?)?.toDouble() ?? 0.0;
                              return ListTile(
                                dense: true,
                                title: Text('${FormatService.formatDate(t['date'])} • ${t['description']}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                                subtitle: Text(
                                  'Ref: ${t['reference']} • Source: ${t['source_module']}'
                                  '${(t['remarks'] ?? '').toString().isNotEmpty ? ' • ${t['remarks']}' : ''}',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                trailing: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      inc > 0 ? '+${FormatService.formatCurrency(inc)}' : '-${FormatService.formatCurrency(dec)}',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                        color: inc > 0 ? Colors.green.shade700 : Colors.red.shade700,
                                      ),
                                    ),
                                    Text(
                                      'Bal: ${FormatService.formatCurrency((t['running_balance'] as num?)?.toDouble() ?? 0.0)} ${t['running_direction_label'] ?? ''}',
                                      style: const TextStyle(fontSize: 10),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                  if (audits.isNotEmpty) ...[
                    const Divider(),
                    const Text('Opening Balance Audit History', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    const SizedBox(height: 4),
                    SizedBox(
                      height: 75,
                      child: ListView.builder(
                        itemCount: audits.length,
                        itemBuilder: (_, i) {
                          final a = audits[i];
                          return Text(
                            '• ${a['action']}: ${FormatService.formatCurrency((a['new_amount'] as num?)?.toDouble() ?? 0.0)} (${a['new_direction']})'
                            ' by ${a['changed_by_username'] ?? 'System'} — ${a['reason'] ?? ''}',
                            style: const TextStyle(fontSize: 11),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
          );
        },
      ),
    );
  }

  Widget _statPill(String label, String value, MaterialColor color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(fontSize: 10, color: color.shade700, fontWeight: FontWeight.w600)),
          Text(value, style: TextStyle(fontSize: 12, color: color.shade900, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final period = _activePeriod;
    final bool isClosed = period?['status'] == 'Closed';
    final bool isInitial = period?['is_initial'] == true;
    final canManage = _can('ledger.periods.manage', 'ledger.accounts', 'manage');
    final canClose = _can('ledger.periods.close', 'ledger.reconciliation', 'perform');
    final canReopen = _can('ledger.periods.reopen', 'ledger.reconciliation', 'perform');

    final filtered = _items.where((it) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return (it['entity_name'] ?? '').toString().toLowerCase().contains(q) ||
          (it['entity_meta'] ?? '').toString().toLowerCase().contains(q);
    }).toList();

    double totOpen = 0, totInc = 0, totDec = 0, totClose = 0;
    for (final it in filtered) {
      totOpen += (it['opening_signed'] as num?)?.toDouble() ?? 0.0;
      totInc += (it['total_increases'] as num?)?.toDouble() ?? 0.0;
      totDec += (it['total_decreases'] as num?)?.toDouble() ?? 0.0;
      totClose += (it['closing_signed'] as num?)?.toDouble() ?? 0.0;
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.screenTitle ?? 'Financial Periods & Balances'),
        actions: [
          if (canManage)
            IconButton(
              tooltip: 'Create Financial Period',
              icon: const Icon(Icons.add_circle_outline),
              onPressed: _showCreatePeriodDialog,
            ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _loadPeriodsAndBalances,
          ),
        ],
      ),
      body: Column(
        children: [
          // Top Period Controls Bar (Responsive Wrap)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (Provider.of<CompanyProvider>(context, listen: false).currentCompanyId == null &&
                    _selectableCompanies.isNotEmpty)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: 180,
                      maxWidth: (MediaQuery.sizeOf(context).width - 24).clamp(180.0, 280.0),
                    ),
                    child: AppStandardDropdown<int>(
                      value: _effectiveCompanyId,
                      items: _selectableCompanies
                          .map((c) => c['id'] is int ? c['id'] as int : int.tryParse(c['id']?.toString() ?? ''))
                          .whereType<int>()
                          .toList(),
                      labelText: 'Company',
                      hintText: 'Select Company',
                      itemLabel: (cid) {
                        final match = _selectableCompanies.firstWhere(
                          (c) => (c['id'] is int ? c['id'] as int : int.tryParse(c['id']?.toString() ?? '')) == cid,
                          orElse: () => {},
                        );
                        return (match['name'] ?? match['company_name'] ?? 'Company #$cid').toString();
                      },
                      onChanged: (val) {
                        if (val == null || val == _effectiveCompanyId) return;
                        setState(() {
                          _effectiveCompanyId = val;
                          _selectedPeriodId = null;
                          _fromDateIso = null;
                          _toDateIso = null;
                        });
                        _loadPeriodsAndBalances();
                      },
                    ),
                  ),
                if (_periods.isEmpty)
                  ElevatedButton.icon(
                    onPressed: canManage ? _showCreatePeriodDialog : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Create Initial Financial Period'),
                  )
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: 200,
                      maxWidth: (MediaQuery.sizeOf(context).width - 24).clamp(200.0, 340.0),
                    ),
                    child: AppStandardDropdown<int>(
                      value: _selectedPeriodId,
                      items: _periods.map((p) => p['id'] as int).toList(),
                      labelText: 'Financial Period',
                      hintText: 'Select Financial Period',
                      itemLabel: (pid) {
                        final p = _periods.firstWhere(
                          (item) => item['id'] == pid,
                          orElse: () => {},
                        );
                        if (p.isEmpty) return 'Period #$pid';
                        return '${p['name']} (${FormatService.formatDate(p['start_date'])} – ${FormatService.formatDate(p['end_date'])}) [${p['status']}]';
                      },
                      onChanged: (val) {
                        if (val == null) return;
                        setState(() {
                          _selectedPeriodId = val;
                          _fromDateIso = null;
                          _toDateIso = null;
                        });
                        _loadBalances();
                      },
                    ),
                  ),
                if (period != null) ...[
                  Chip(
                    avatar: Icon(isClosed ? Icons.lock : Icons.lock_open, size: 16, color: isClosed ? Colors.red : Colors.green),
                    label: Text(isClosed ? 'Closed Period' : (isInitial ? 'Open (Initial)' : 'Open (Carry-Forward)'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.date_range, size: 16),
                    label: Text('From: ${_fromDateIso != null ? FormatService.formatDate(_fromDateIso) : FormatService.formatDate(period['start_date'])}'),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: DateTime.tryParse(_fromDateIso ?? period['start_date'].toString()) ?? DateTime.now(),
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) {
                        setState(() => _fromDateIso = FormatService.toIsoDate(picked));
                        _loadBalances();
                      }
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event_available, size: 16),
                    label: Text('As-Of: ${_toDateIso != null ? FormatService.formatDate(_toDateIso) : FormatService.formatDate(period['end_date'])}'),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: DateTime.tryParse(_toDateIso ?? period['end_date'].toString()) ?? DateTime.now(),
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) {
                        setState(() => _toDateIso = FormatService.toIsoDate(picked));
                        _loadBalances();
                      }
                    },
                  ),
                  if (_fromDateIso != null || _toDateIso != null)
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _fromDateIso = null;
                          _toDateIso = null;
                        });
                        _loadBalances();
                      },
                      child: const Text('Reset Dates'),
                    ),
                  if (!isClosed && isInitial && _entityType == 'payment_account' && canManage)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.download_for_offline_outlined, size: 16),
                      label: const Text('Import Account Openings'),
                      onPressed: _importAccountOpenings,
                    ),
                  if (!isClosed && canClose)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.deepOrange),
                      icon: const Icon(Icons.lock_clock, size: 16, color: Colors.white),
                      label: const Text('Close & Carry Forward', style: TextStyle(color: Colors.white)),
                      onPressed: _closeCurrentPeriod,
                    ),
                  if (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                      Provider.of<CompanyProvider>(context, listen: false)
                          .hasPermission('ledger.daily', 'view') ||
                      Provider.of<CompanyProvider>(context, listen: false)
                          .hasPermission('ledger', 'read') ||
                      Provider.of<CompanyProvider>(context, listen: false)
                          .hasPermission('ledger', 'manage'))
                    OutlinedButton.icon(
                      key: const Key('fp_open_daily_ledger_btn'),
                      icon: const Icon(Icons.menu_book_outlined, size: 16),
                      label: const Text('Daily Ledger'),
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const DailyLedgerScreen(),
                          ),
                        );
                      },
                    ),
                  if (isClosed && canReopen)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.lock_open, size: 16),
                      label: const Text('Reopen Period'),
                      onPressed: _reopenCurrentPeriod,
                    ),
                ],
              ],
            ),
          ),

          // Category Selector
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: _categories.map((c) {
                final sel = c['key'] == _entityType;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: Icon(c['icon'] as IconData, size: 16),
                    label: Text(c['label'] as String),
                    selected: sel,
                    onSelected: (_) {
                      setState(() => _entityType = c['key'] as String);
                      _loadBalances();
                    },
                  ),
                );
              }).toList(),
            ),
          ),

          // Search + Category Summary Bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: TextField(
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search, size: 18),
                      hintText: 'Filter ${_catMeta['label']}...',
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (v) => setState(() => _searchQuery = v),
                  ),
                ),
                _statPill(
                  'Net Opening',
                  '${FormatService.formatCurrency(totOpen.abs())} ${totOpen >= 0 ? 'Dr' : 'Cr'}',
                  Colors.blue,
                ),
                _statPill(_catMeta['inc'].toString(), FormatService.formatCurrency(totInc), Colors.teal),
                _statPill(_catMeta['dec'].toString(), FormatService.formatCurrency(totDec), Colors.orange),
                _statPill(
                  'Net Closing',
                  '${FormatService.formatCurrency(totClose.abs())} ${totClose >= 0 ? 'Dr' : 'Cr'}',
                  Colors.indigo,
                ),
              ],
            ),
          ),

          const Divider(height: 1),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: const TextStyle(color: Colors.red))))
                    : _periods.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.calendar_month_outlined, size: 48, color: Colors.grey),
                                const SizedBox(height: 10),
                                const Text('No Financial Periods configured for this company yet.'),
                                const SizedBox(height: 8),
                                if (canManage)
                                  ElevatedButton.icon(
                                    onPressed: _showCreatePeriodDialog,
                                    icon: const Icon(Icons.add),
                                    label: const Text('Create Financial Period'),
                                  ),
                              ],
                            ),
                          )
                        : filtered.isEmpty
                            ? Center(child: Text('No ${_catMeta['label']} records found.'))
                            : ListView.builder(
                                padding: const EdgeInsets.all(10),
                                itemCount: filtered.length,
                                itemBuilder: (_, idx) {
                                  final r = filtered[idx];
                                  final openAmt = (r['opening_balance'] as num?)?.toDouble() ?? 0.0;
                                  final closeAmt = (r['closing_balance'] as num?)?.toDouble() ?? 0.0;
                                  final incAmt = (r['total_increases'] as num?)?.toDouble() ?? 0.0;
                                  final decAmt = (r['total_decreases'] as num?)?.toDouble() ?? 0.0;
                                  final canEditOpen = !isClosed && (isInitial ? canManage : canReopen);

                                  return Card(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          LayoutBuilder(
                                            builder: (ctx, box) {
                                              final titleCol = Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    (r['entity_name'] ?? '').toString(),
                                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                                  ),
                                                  if ((r['entity_meta'] ?? '').toString().isNotEmpty)
                                                    Text((r['entity_meta'] ?? '').toString(), style: const TextStyle(fontSize: 11, color: Colors.grey)),
                                                ],
                                              );
                                              final actionButtons = Wrap(
                                                spacing: 6,
                                                runSpacing: 6,
                                                children: [
                                                  if (canEditOpen)
                                                    OutlinedButton.icon(
                                                      icon: const Icon(Icons.edit_note, size: 16),
                                                      label: Text(isInitial ? 'Set Opening' : 'Adjust Opening', style: const TextStyle(fontSize: 12)),
                                                      onPressed: () => _showOpeningBalanceDialog(r),
                                                    ),
                                                  ElevatedButton.icon(
                                                    key: Key('fp_entity_ledger_btn_${r['entity_type']}_${r['entity_id']}'),
                                                    icon: const Icon(Icons.receipt_long, size: 16),
                                                    label: Text(
                                                      'Ledger • ${FormatService.formatCurrency(closeAmt)}',
                                                      style: const TextStyle(fontSize: 12),
                                                    ),
                                                    onPressed: () => _showEntityLedgerDialog(r),
                                                  ),
                                                ],
                                              );
                                              if (box.maxWidth < 430) {
                                                return Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    titleCol,
                                                    const SizedBox(height: 8),
                                                    actionButtons,
                                                  ],
                                                );
                                              }
                                              return Row(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Expanded(child: titleCol),
                                                  const SizedBox(width: 8),
                                                  actionButtons,
                                                ],
                                              );
                                            },
                                          ),
                                          const SizedBox(height: 8),
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 6,
                                            children: [
                                              _statPill('Opening (${r['opening_source_type']})', '${FormatService.formatCurrency(openAmt)} • ${r['opening_direction_label']}', Colors.blue),
                                              _statPill(_catMeta['inc'].toString(), FormatService.formatCurrency(incAmt), Colors.teal),
                                              _statPill(_catMeta['dec'].toString(), FormatService.formatCurrency(decAmt), Colors.orange),
                                              _statPill('Closing (${r['transaction_count']} txns)', '${FormatService.formatCurrency(closeAmt)} • ${r['closing_direction_label']}', Colors.indigo),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
          ),
        ],
      ),
    );
  }
}
