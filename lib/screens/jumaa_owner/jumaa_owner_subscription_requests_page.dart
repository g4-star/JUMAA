import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class JumaaOwnerSubscriptionRequestsPage extends StatefulWidget {
  const JumaaOwnerSubscriptionRequestsPage({super.key});

  @override
  State<JumaaOwnerSubscriptionRequestsPage> createState() =>
      _JumaaOwnerSubscriptionRequestsPageState();
}

class _JumaaOwnerSubscriptionRequestsPageState
    extends State<JumaaOwnerSubscriptionRequestsPage> {
  final SupabaseClient _supabase = Supabase.instance.client;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _requests = [];
  final Map<String, Map<String, dynamic>> _owners = {};
  final Map<String, Map<String, dynamic>> _subscriptions = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _money(dynamic value) {
    final amount = double.tryParse(value?.toString() ?? '') ?? 0;
    return 'KSh ${amount.toStringAsFixed(2)}';
  }

  String _date(dynamic value) {
    if (value == null) return 'Not scheduled';
    final date = DateTime.tryParse(value.toString());
    if (date == null) return 'Not scheduled';
    final local = date.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/'
        '${local.month.toString().padLeft(2, '0')}/${local.year}';
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; });
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) throw Exception('Sign in as a JUMAA platform owner.');
      final profile = await _supabase
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();
      if (profile?['role']?.toString().toLowerCase() != 'jumaa_owner') {
        throw Exception('Only the JUMAA platform owner can review these requests.');
      }

      final rows = await _supabase
          .from('owner_requests')
          .select('*')
          .eq('request_type', 'subscription_extension')
          .eq('status', 'pending')
          .order('created_at', ascending: true);
      final requests = List<Map<String, dynamic>>.from(rows);
      final ownerIds = requests
          .map((row) => row['owner_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

      _owners.clear();
      _subscriptions.clear();
      if (ownerIds.isNotEmpty) {
        final ownerRows = await _supabase
            .from('profiles')
            .select('id,full_name,email,phone')
            .inFilter('id', ownerIds);
        for (final row in ownerRows) {
          final item = Map<String, dynamic>.from(row);
          _owners[item['id'].toString()] = item;
        }

        final subscriptionRows = await _supabase
            .from('owner_subscriptions')
            .select('owner_id,status,current_monthly_fee,upcoming_monthly_fee,outstanding_balance,credit_balance,next_payment_at,temporary_access_until')
            .inFilter('owner_id', ownerIds);
        for (final row in subscriptionRows) {
          final item = Map<String, dynamic>.from(row);
          _subscriptions[item['owner_id'].toString()] = item;
        }
      }

      if (!mounted) return;
      setState(() { _requests = requests; _loading = false; });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _approve(Map<String, dynamic> request) async {
    final expiry = await showDatePicker(
      context: context,
      initialDate: DateTime.now().add(const Duration(days: 7)),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      helpText: 'Choose the last day of temporary full access',
    );
    if (expiry == null || !mounted) return;

    final reasonController = TextEditingController(text: 'Temporary subscription payment extension');
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Approve temporary access'),
        content: TextField(
          controller: reasonController,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Administrator note',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, reasonController.text.trim()), child: const Text('Approve')),
        ],
      ),
    );
    reasonController.dispose();
    if (reason == null || reason.trim().length < 5) return;

    final expiresAt = DateTime(expiry.year, expiry.month, expiry.day, 23, 59, 59);
    try {
      final response = await _supabase.rpc(
        'grant_jumaa_owner_subscription_extension',
        params: {
          'p_request_id': request['id'],
          'p_expires_at': expiresAt.toUtc().toIso8601String(),
          'p_reason': reason.trim(),
        },
      );
      if (response is! Map || response['success'] != true) {
        throw Exception('The temporary access extension was not approved.');
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Temporary access approved and owner notified.')),
      );
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  Future<void> _reject(Map<String, dynamic> request) async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Decline request'),
        content: TextField(
          controller: controller,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Reason for declining',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Decline'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (reason == null || reason.trim().length < 5) return;

    try {
      final response = await _supabase.rpc(
        'reject_jumaa_owner_subscription_extension',
        params: {'p_request_id': request['id'], 'p_reason': reason.trim()},
      );
      if (response is! Map || response['success'] != true) {
        throw Exception('The subscription assistance request was not declined.');
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Request declined and owner notified.')),
      );
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  Widget _requestCard(Map<String, dynamic> request) {
    final ownerId = request['owner_id']?.toString() ?? '';
    final owner = _owners[ownerId] ?? {};
    final subscription = _subscriptions[ownerId] ?? {};
    final name = owner['full_name']?.toString().trim().isNotEmpty == true
        ? owner['full_name'].toString()
        : owner['email']?.toString() ?? 'Property owner';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const CircleAvatar(child: Icon(Icons.person_outline)),
                const SizedBox(width: 10),
                Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
                Chip(label: Text(subscription['status']?.toString().toUpperCase() ?? 'UNKNOWN')),
              ],
            ),
            const SizedBox(height: 8),
            if ((owner['email']?.toString() ?? '').isNotEmpty)
              Text(owner['email'].toString(), style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
            if ((owner['phone']?.toString() ?? '').isNotEmpty)
              Text(owner['phone'].toString(), style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
            const Divider(height: 20),
            Text(request['subject']?.toString() ?? 'Subscription access request', style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 5),
            Text(request['message']?.toString() ?? ''),
            const SizedBox(height: 12),
            _detail('Current monthly subscription', _money(subscription['current_monthly_fee'])),
            _detail('Outstanding balance', _money(subscription['outstanding_balance'])),
            _detail('Advance credit', _money(subscription['credit_balance'])),
            _detail('Renewal date', _date(subscription['next_payment_at'])),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _reject(request),
                    icon: const Icon(Icons.close),
                    label: const Text('Decline'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _approve(request),
                    icon: const Icon(Icons.lock_open),
                    label: const Text('Grant access'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _detail(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(color: Colors.grey.shade700, fontSize: 12))),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Subscription Assistance Requests'),
        actions: [
          IconButton(onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
              : _requests.isEmpty
                  ? RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        children: const [
                          SizedBox(height: 180),
                          Icon(Icons.inbox_outlined, size: 52, color: Colors.grey),
                          SizedBox(height: 12),
                          Center(child: Text('No pending subscription assistance requests.')),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.all(14),
                        children: _requests.map(_requestCard).toList(),
                      ),
                    ),
    );
  }
}
