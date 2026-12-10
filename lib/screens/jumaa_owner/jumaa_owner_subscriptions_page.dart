import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'jumaa_owner_subscription_requests_page.dart';

class JumaaOwnerSubscriptionsPage extends StatefulWidget {
  const JumaaOwnerSubscriptionsPage({super.key});

  @override
  State<JumaaOwnerSubscriptionsPage> createState() =>
      _JumaaOwnerSubscriptionsPageState();
}

class _JumaaOwnerSubscriptionsPageState extends State<JumaaOwnerSubscriptionsPage> {
  final SupabaseClient _supabase = Supabase.instance.client;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _subscriptions = [];
  final Map<String, Map<String, dynamic>> _owners = {};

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
    final parsed = DateTime.tryParse(value.toString());
    if (parsed == null) return 'Not scheduled';
    final date = parsed.toLocal();
    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; });
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) throw Exception('Sign in as a JUMAA administrator.');
      final profile = await _supabase
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();
      if (profile?['role']?.toString().toLowerCase() != 'jumaa_owner') {
        throw Exception('This page is available to JUMAA administrators only.');
      }

      final rows = await _supabase
          .from('owner_subscriptions')
          .select('*')
          .order('next_payment_at', ascending: true);
      final subscriptions = List<Map<String, dynamic>>.from(rows);
      final ownerIds = subscriptions
          .map((row) => row['owner_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

      _owners.clear();
      if (ownerIds.isNotEmpty) {
        final ownerRows = await _supabase
            .from('profiles')
            .select('id,full_name,email,phone')
            .inFilter('id', ownerIds);
        for (final row in ownerRows) {
          final item = Map<String, dynamic>.from(row);
          _owners[item['id'].toString()] = item;
        }
      }

      if (!mounted) return;
      setState(() { _subscriptions = subscriptions; _loading = false; });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Widget _subscriptionCard(Map<String, dynamic> row) {
    final ownerId = row['owner_id']?.toString() ?? '';
    final owner = _owners[ownerId] ?? {};
    final name = owner['full_name']?.toString().trim().isNotEmpty == true
        ? owner['full_name'].toString()
        : owner['email']?.toString() ?? 'Property owner';
    final status = row['status']?.toString().toLowerCase() ?? 'unknown';
    final statusColor = status == 'active' || status == 'trial'
        ? Colors.green
        : status == 'suspended'
            ? Colors.red
            : Colors.orange;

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
                Expanded(child: Text(name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900))),
                Chip(
                  label: Text(status.toUpperCase()),
                  labelStyle: TextStyle(color: statusColor, fontWeight: FontWeight.w800),
                  side: BorderSide(color: statusColor.withValues(alpha: 0.35)),
                ),
              ],
            ),
            if ((owner['email']?.toString() ?? '').isNotEmpty)
              Text(owner['email'].toString(), style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
            if ((owner['phone']?.toString() ?? '').isNotEmpty)
              Text(owner['phone'].toString(), style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
            const Divider(height: 22),
            _detail('Combined monthly rental value', _money(row['current_monthly_rent'])),
            _detail('Current monthly subscription', _money(row['current_monthly_fee'])),
            _detail('Upcoming monthly rental value', _money(row['upcoming_monthly_rent'])),
            _detail('Upcoming monthly subscription', _money(row['upcoming_monthly_fee'])),
            _detail('Advance credit', _money(row['credit_balance'])),
            _detail('Outstanding balance', _money(row['outstanding_balance'])),
            _detail('Next renewal', _date(row['next_payment_at'])),
            if (row['temporary_access_until'] != null)
              _detail('Temporary access until', _date(row['temporary_access_until'])),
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

  Future<void> _openRequests() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const JumaaOwnerSubscriptionRequestsPage()),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Owner Subscriptions'),
        actions: [
          IconButton(
            tooltip: 'Subscription assistance requests',
            onPressed: _openRequests,
            icon: const Icon(Icons.support_agent_outlined),
          ),
          IconButton(
            tooltip: 'Refresh subscriptions',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
              : _subscriptions.isEmpty
                  ? RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        children: const [
                          SizedBox(height: 180),
                          Icon(Icons.receipt_long_outlined, size: 52, color: Colors.grey),
                          SizedBox(height: 12),
                          Center(child: Text('No owner subscriptions found.')),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.all(14),
                        children: [
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Text(
                                'Each property owner has one subscription calculated from the combined monthly rent of all their properties.',
                                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                              ),
                            ),
                          ),
                          ..._subscriptions.map(_subscriptionCard),
                        ],
                      ),
                    ),
    );
  }
}
