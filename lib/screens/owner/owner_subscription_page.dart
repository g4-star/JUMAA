import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'owner_rent_setup_page.dart';

class OwnerSubscriptionPage extends StatefulWidget {
  const OwnerSubscriptionPage({super.key});

  @override
  State<OwnerSubscriptionPage> createState() => _OwnerSubscriptionPageState();
}

class _OwnerSubscriptionPageState extends State<OwnerSubscriptionPage> {
  final SupabaseClient _supabase = Supabase.instance.client;
  final TextEditingController _amountController = TextEditingController();
  bool _loading = true;
  bool _paying = false;
  String? _error;
  Map<String, dynamic>? _account;
  List<Map<String, dynamic>> _payments = [];
  List<Map<String, dynamic>> _ledger = [];

  double _number(dynamic value) =>
      double.tryParse(value?.toString() ?? '') ?? 0;

  double get _monthlyFee => _number(_account?['next_monthly_fee']);
  double get _credit => _number(_account?['credit_balance']);
  int get _missingRentCount =>
      int.tryParse(_account?['missing_rent_unit_count']?.toString() ?? '') ?? 0;
  double get _amountDue => _missingRentCount > 0
      ? 0
      : (_monthlyFee - _credit).clamp(0, double.infinity);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) throw Exception('Please sign in again.');

      final rows = await _supabase
          .from('owner_subscription_accounts')
          .select('*')
          .eq('owner_id', user.id)
          .maybeSingle();
      if (rows == null) {
        throw Exception('No subscription account was found. Register a property with at least one rentable unit or contact JUMAA support.');
      }

      final paymentRows = await _supabase
          .from('owner_subscription_payments')
          .select('id,amount,amount_applied,credit_generated,reference,status,paid_at,created_at')
          .eq('owner_id', user.id)
          .order('created_at', ascending: false)
          .limit(30);
      final ledgerRows = await _supabase
          .from('owner_subscription_ledger')
          .select('entry_type,amount,amount_applied,credit_balance_after,description,created_at')
          .eq('owner_id', user.id)
          .order('created_at', ascending: false)
          .limit(30);

      if (!mounted) return;
      setState(() {
        _account = Map<String, dynamic>.from(rows);
        _payments = List<Map<String, dynamic>>.from(paymentRows);
        _ledger = List<Map<String, dynamic>>.from(ledgerRows);
        _amountController.text = _amountDue.toStringAsFixed(0);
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

  String _money(dynamic value) {
    final amount = _number(value);
    return 'KSh ${amount.toStringAsFixed(0)}';
  }

  String _date(dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return '—';
    final local = parsed.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/'
        '${local.month.toString().padLeft(2, '0')}/${local.year}';
  }

  Future<void> _pay() async {
    if (_paying) return;
    final user = _supabase.auth.currentUser;
    if (user == null) return;
    if (_missingRentCount > 0) {
      _message('Complete monthly rent details for all units before paying a calculated subscription.', error: true);
      return;
    }

    final amount = int.tryParse(_amountController.text.trim());
    if (amount == null || amount < 1) {
      _message('Enter a payment amount of at least KSh 1.', error: true);
      return;
    }

    setState(() => _paying = true);
    try {
      final response = await _supabase.functions.invoke(
        'initialize-owner-subscription-payment',
        body: {'amount': amount},
      );
      final data = response.data;
      if (response.status != 200 || data is! Map || data['success'] != true) {
        throw Exception(data is Map ? data['error']?.toString() : 'Could not start payment.');
      }
      final checkout = Uri.tryParse(data['authorization_url']?.toString() ?? '');
      if (checkout == null ||
          checkout.scheme != 'https' ||
          checkout.host != 'checkout.paystack.com') {
        throw Exception('The payment provider returned an invalid checkout URL.');
      }
      final opened = await launchUrl(checkout, mode: LaunchMode.externalApplication);
      if (!opened) throw Exception('Could not open the payment page.');
      _message('Complete your payment securely with Paystack. JUMAA will update your balance after the payment is verified.');
      await _load();
    } catch (error) {
      _message('Payment could not be started: ${error.toString().replaceFirst('Exception: ', '')}', error: true);
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  void _message(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? Colors.red : null,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _metric(String label, String value, {Color? color}) {
    return Expanded(
      child: Card(
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
              const SizedBox(height: 7),
              Text(value, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: color)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('JUMAA Subscription'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading || _paying ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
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
                        const Icon(Icons.error_outline, size: 48),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Try again')),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (_missingRentCount > 0)
                        Card(
                          elevation: 0,
                          color: Colors.orange.withValues(alpha: .08),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(
                                  children: [
                                    Icon(Icons.warning_amber_rounded, color: Colors.orange),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Complete your unit rent details',
                                        style: TextStyle(fontWeight: FontWeight.w800),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'JUMAA found $_missingRentCount unit(s) without a monthly rent amount. Your existing subscription price is protected, but a new combined subscription cannot be calculated until every unit has a rent.',
                                  style: const TextStyle(height: 1.4),
                                ),
                                const SizedBox(height: 12),
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.icon(
                                    onPressed: () async {
                                      final saved = await Navigator.of(context).push<bool>(
                                        MaterialPageRoute(
                                          builder: (_) => const OwnerRentSetupPage(),
                                        ),
                                      );
                                      if (saved == true) await _load();
                                    },
                                    icon: const Icon(Icons.edit_note_rounded),
                                    label: const Text('Review Unit Rents'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Card(
                        elevation: 0,
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('COMBINED PROPERTY SUBSCRIPTION', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: .5)),
                              const SizedBox(height: 16),
                              Text(_money(_account?['monthly_rental_value']), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
                              Text('Combined monthly rental value across all your properties', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                              const Divider(height: 28),
                              Row(
                                children: [
                                  _metric('Upcoming monthly fee', _money(_monthlyFee)),
                                  _metric('Available credit', _money(_credit), color: Colors.green),
                                ],
                              ),
                              Row(
                                children: [
                                  _metric('Amount to pay', _money(_amountDue)),
                                  _metric('Account status', (_account?['status'] ?? 'unknown').toString().toUpperCase()),
                                ],
                              ),
                              const SizedBox(height: 8),
                              _detail('Next renewal date', _date(_account?['next_payment_at'])),
                              _detail('Trial ends', _date(_account?['trial_ends_at'])),
                              if (_account?['extension_until'] != null)
                                _detail('Temporary access until', _date(_account?['extension_until'])),
                            ],
                          ),
                        ),
                      ),
                      Card(
                        elevation: 0,
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('MAKE A PAYMENT', style: TextStyle(fontWeight: FontWeight.w800)),
                              const SizedBox(height: 8),
                              Text(
                                _missingRentCount > 0
                                    ? 'Complete the rent setup above before making a subscription payment.'
                                    : 'Pay the amount due or enter a higher amount. Any extra verified payment stays as credit and is automatically used for future months.',
                                style: TextStyle(color: Colors.grey.shade600, height: 1.4),
                              ),
                              const SizedBox(height: 14),
                              TextField(
                                controller: _amountController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Amount to pay (KSh)',
                                  border: OutlineInputBorder(),
                                  prefixText: 'KSh ',
                                ),
                              ),
                              const SizedBox(height: 14),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                  onPressed: _paying || _missingRentCount > 0 ? null : _pay,
                                  icon: _paying
                                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                      : const Icon(Icons.lock_outline),
                                  label: Text(_paying ? 'Opening secure checkout...' : 'Pay Now'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(4, 18, 4, 8),
                        child: Text('PAYMENT HISTORY', style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                      if (_payments.isEmpty)
                        const Card(child: ListTile(title: Text('No subscription payments yet.')))
                      else
                        ..._payments.map((payment) => Card(
                          elevation: 0,
                          child: ListTile(
                            leading: Icon(
                              payment['status'] == 'successful' ? Icons.check_circle : Icons.payment,
                              color: payment['status'] == 'successful' ? Colors.green : Colors.orange,
                            ),
                            title: Text(_money(payment['amount']), style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text(
                              '${payment['reference'] ?? 'Payment'} • ${_date(payment['paid_at'] ?? payment['created_at'])}\n'
                              'Applied: ${_money(payment['amount_applied'])} • Credit added: ${_money(payment['credit_generated'])}',
                            ),
                            trailing: Text((payment['status'] ?? 'pending').toString().toUpperCase(), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800)),
                          ),
                        )),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(4, 18, 4, 8),
                        child: Text('SUBSCRIPTION ACCOUNT ACTIVITY', style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                      if (_ledger.isEmpty)
                        const Card(child: ListTile(title: Text('No account activity yet.')))
                      else
                        ..._ledger.map((entry) => Card(
                          elevation: 0,
                          child: ListTile(
                            leading: const Icon(Icons.receipt_long_outlined),
                            title: Text(
                              '${_money(entry['amount'])} • ${(entry['entry_type'] ?? '').toString().replaceAll('_', ' ').toUpperCase()}',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                            subtitle: Text(
                              '${entry['description'] ?? ''}\nCredit after entry: ${_money(entry['credit_balance_after'])} • ${_date(entry['created_at'])}',
                            ),
                          ),
                        )),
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
}
