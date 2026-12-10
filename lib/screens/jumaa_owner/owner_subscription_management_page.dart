import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class OwnerSubscriptionManagementPage extends StatefulWidget {
  const OwnerSubscriptionManagementPage({super.key});

  @override
  State<OwnerSubscriptionManagementPage> createState() =>
      _OwnerSubscriptionManagementPageState();
}

class _OwnerSubscriptionManagementPageState
    extends State<OwnerSubscriptionManagementPage> {
  final SupabaseClient _supabase = Supabase.instance.client;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _accounts = [];
  final Map<String, Map<String, dynamic>> _owners = {};
  final Map<String, double> _legacyCreditPending = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  double _number(dynamic value) =>
      double.tryParse(value?.toString() ?? '') ?? 0;

  String _money(dynamic value) =>
      'KSh ${_number(value).toStringAsFixed(0)}';

  String _date(dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return '—';
    final local = parsed.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/'
        '${local.month.toString().padLeft(2, '0')}/${local.year}';
  }

  Color _statusColor(String status) {
    switch (status.toLowerCase()) {
      case 'active':
        return Colors.green;
      case 'trial':
        return Colors.blue;
      case 'past_due':
        return Colors.orange;
      case 'suspended':
        return Colors.red;
      default:
        return Colors.blueGrey;
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) throw Exception('Sign in as the JUMAA platform owner.');
      final profile = await _supabase
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();
      if (profile?['role']?.toString() != 'jumaa_owner') {
        throw Exception('Only the JUMAA platform owner can manage subscriptions.');
      }

      final rows = await _supabase
          .from('owner_subscription_accounts')
          .select('*')
          .order('next_payment_at', ascending: true);
      final accounts = List<Map<String, dynamic>>.from(rows);
      final ownerIds = accounts
          .map((row) => row['owner_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      _owners.clear();
      _legacyCreditPending.clear();
      if (ownerIds.isNotEmpty) {
        final ownerRows = await _supabase
            .from('profiles')
            .select('id,full_name,email,phone')
            .inFilter('id', ownerIds);
        for (final row in ownerRows) {
          final item = Map<String, dynamic>.from(row);
          _owners[item['id'].toString()] = item;
        }

        final legacyRows = await _supabase
            .from('subscriptions')
            .select('owner_id,legacy_credit_amount,legacy_credit_reviewed_amount')
            .inFilter('owner_id', ownerIds);
        for (final row in legacyRows) {
          final ownerId = row['owner_id']?.toString() ?? '';
          final legacy = _number(row['legacy_credit_amount']);
          final reviewed = _number(row['legacy_credit_reviewed_amount']);
          final pending = (legacy - reviewed).clamp(0, double.infinity).toDouble();
          _legacyCreditPending[ownerId] =
              (_legacyCreditPending[ownerId] ?? 0) + pending;
        }
      }

      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _reviewLegacyCredit(
    Map<String, dynamic> account,
    double pending,
  ) async {
    final amountController = TextEditingController(text: pending.toStringAsFixed(0));
    final reasonController = TextEditingController(
      text: 'Reviewed historical property subscription credit during owner-level billing migration.',
    );
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Review historical subscription credit'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Unreviewed historical credit: ${_money(pending)}'),
            const SizedBox(height: 12),
            TextField(
              controller: amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Credit to approve (KSh)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Review reason',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, {
              'amount': amountController.text.trim(),
              'reason': reasonController.text.trim(),
            }),
            child: const Text('Record review'),
          ),
        ],
      ),
    );
    amountController.dispose();
    reasonController.dispose();
    if (result == null) return;

    final amount = double.tryParse(result['amount'] ?? '');
    final reason = result['reason'] ?? '';
    if (amount == null || amount < 0 || amount > pending || reason.length < 5) {
      _message('Enter an amount within the pending credit and a reason of at least five characters.', error: true);
      return;
    }

    try {
      await _supabase.rpc(
        'review_jumaa_legacy_owner_subscription_credit',
        params: {
          'p_owner_id': account['owner_id'],
          'p_approved_amount': amount,
          'p_reason': reason,
        },
      );
      _message('Historical credit review recorded.');
      await _load();
    } catch (error) {
      _message('Could not review historical credit: $error', error: true);
    }
  }

  Future<void> _grantExtension(Map<String, dynamic> account) async {
    final daysController = TextEditingController(text: '7');
    final reasonController = TextEditingController(
      text: 'Temporary subscription payment extension approved by JUMAA.',
    );
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Temporarily restore account'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Owner: ${_owners[account['owner_id']]?['full_name'] ?? account['owner_id']}'),
            const SizedBox(height: 12),
            TextField(
              controller: daysController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Access extension (days)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Reason (required)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, {
              'days': daysController.text.trim(),
              'reason': reasonController.text.trim(),
            }),
            child: const Text('Grant access'),
          ),
        ],
      ),
    );
    daysController.dispose();
    reasonController.dispose();
    if (result == null) return;

    final days = int.tryParse(result['days'] ?? '');
    final reason = result['reason'] ?? '';
    if (days == null || days < 1 || days > 365 || reason.length < 5) {
      _message('Enter 1–365 days and a reason of at least five characters.', error: true);
      return;
    }

    try {
      final expiry = DateTime.now().add(Duration(days: days)).toUtc();
      await _supabase.rpc(
        'grant_jumaa_owner_subscription_extension',
        params: {
          'p_owner_id': account['owner_id'],
          'p_expires_at': expiry.toIso8601String(),
          'p_reason': reason,
          'p_request_id': null,
        },
      );
      _message('Temporary access granted until ${_date(expiry.toIso8601String())}.');
      await _load();
    } catch (error) {
      _message('Could not grant temporary access: $error', error: true);
    }
  }

  void _message(String value, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(value),
        backgroundColor: error ? Colors.red : null,
      ),
    );
  }

  Widget _accountCard(Map<String, dynamic> account) {
    final ownerId = account['owner_id']?.toString() ?? '';
    final owner = _owners[ownerId] ?? {};
    final status = account['status']?.toString() ?? 'unknown';
    final credit = _number(account['credit_balance']);
    final fee = _number(account['next_monthly_fee']);
    final amountDue = (fee - credit).clamp(0, double.infinity);
    final extensionUntil = account['extension_until'];
    final legacyPending = _legacyCreditPending[ownerId] ?? 0;

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        owner['full_name']?.toString() ?? owner['email']?.toString() ?? ownerId,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                      ),
                      Text(owner['email']?.toString() ?? '', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                    ],
                  ),
                ),
                Chip(
                  label: Text(status.toUpperCase()),
                  backgroundColor: _statusColor(status).withValues(alpha: .12),
                  labelStyle: TextStyle(color: _statusColor(status), fontWeight: FontWeight.w800, fontSize: 10),
                  side: BorderSide.none,
                ),
              ],
            ),
            const Divider(height: 22),
            _detail('Combined monthly rental value', _money(account['monthly_rental_value'])),
            _detail('Upcoming monthly fee', _money(fee)),
            _detail('Units missing rent', (account['missing_rent_unit_count'] ?? 0).toString()),
            _detail('Available subscription credit', _money(credit)),
            _detail('Amount currently to fund', _money(amountDue)),
            _detail('Next renewal date', _date(account['next_payment_at'])),
            if (legacyPending > 0)
              _detail('Historical credit awaiting review', _money(legacyPending)),
            if (extensionUntil != null)
              _detail('Temporary access expiry', _date(extensionUntil)),
            if (legacyPending > 0) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _reviewLegacyCredit(account, legacyPending),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('REVIEW HISTORICAL CREDIT'),
                ),
              ),
            ],
            if (status == 'suspended' || status == 'past_due') ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _grantExtension(account),
                  icon: const Icon(Icons.lock_open_rounded),
                  label: const Text('TEMPORARILY UNSUSPEND ACCOUNT'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _detail(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(color: Colors.grey.shade600, fontSize: 12))),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Owner Subscriptions'),
        actions: [
          IconButton(onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              : _accounts.isEmpty
                  ? const Center(child: Text('No owner subscription accounts found.'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          Text('${_accounts.length} owner subscription accounts', style: const TextStyle(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 12),
                          ..._accounts.map(_accountCard),
                        ],
                      ),
                    ),
    );
  }
}
