import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

class OwnerSubscriptionPage extends StatefulWidget {
  const OwnerSubscriptionPage({super.key});

  @override
  State<OwnerSubscriptionPage> createState() => _OwnerSubscriptionPageState();
}

class _OwnerSubscriptionPageState extends State<OwnerSubscriptionPage> with WidgetsBindingObserver {
  final SupabaseClient _supabase = Supabase.instance.client;
  final TextEditingController _amountController = TextEditingController();
  bool _loading = true;
  bool _paying = false;
  String? _error;
  Map<String, dynamic>? _subscription;
  List<Map<String, dynamic>> _properties = [];
  List<Map<String, dynamic>> _payments = [];
  List<Map<String, dynamic>> _legacyPayments = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_loading) {
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _amountController.dispose();
    super.dispose();
  }

  double _number(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  double _unitRent(Map<String, dynamic> unit) {
    final monthlyRent = _number(unit['monthly_rent']);
    return monthlyRent > 0 ? monthlyRent : _number(unit['rent']);
  }

  String _money(dynamic value) {
    final amount = _number(value);
    final formatted = amount == amount.roundToDouble()
        ? amount.toStringAsFixed(0)
        : amount.toStringAsFixed(2);
    return 'KSh $formatted';
  }

  String _date(dynamic value) {
    if (value == null) return 'Not scheduled';
    final parsed = DateTime.tryParse(value.toString());
    if (parsed == null) return 'Not scheduled';
    final local = parsed.toLocal();
    const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${local.day} ${months[local.month - 1]} ${local.year}';
  }

  double get _legacyCreditPending =>
      (_number(_subscription?['legacy_credit_amount']) -
              _number(_subscription?['legacy_credit_reviewed_amount']))
          .clamp(0, double.infinity)
          .toDouble();
  double get _credit => _number(_subscription?['credit_balance']);
  double get _outstanding => _number(_subscription?['outstanding_balance']);
  double get _currentFee => _number(_subscription?['current_monthly_fee']);
  double get _upcomingFee => _number(_subscription?['upcoming_monthly_fee']);
  bool get _isDueNow {
    final status = _subscription?['status']?.toString().toLowerCase() ?? '';
    if (status == 'past_due' || status == 'suspended') return true;
    final dueAt = DateTime.tryParse(
      _subscription?['next_payment_at']?.toString() ?? '',
    );
    return dueAt != null && !dueAt.isAfter(DateTime.now());
  }

  double get _amountDue {
    if (_outstanding > 0) return _outstanding;
    if (!_isDueNow) return 0;
    return (_currentFee - _credit).clamp(0, double.infinity).toDouble();
  }

  double get _nextExpectedPayment {
    final expectedFee = _upcomingFee > 0 ? _upcomingFee : _currentFee;
    return (expectedFee - _credit).clamp(0, double.infinity).toDouble();
  }

  double get _suggestedPayment =>
      _amountDue > 0 ? _amountDue : _nextExpectedPayment;

  Future<void> _load() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; });

    try {
      final user = _supabase.auth.currentUser;
      if (user == null) throw Exception('Please sign in again.');

      final subscriptionResponse = await _supabase
          .from('owner_subscriptions')
          .select()
          .eq('owner_id', user.id)
          .maybeSingle();
      if (subscriptionResponse == null) {
        throw Exception('Your subscription account is being prepared. Please refresh shortly.');
      }

      final propertyRows = await _supabase
          .from('properties')
          .select('id,name')
          .eq('owner_id', user.id)
          .order('created_at', ascending: true);
      final propertyIds = propertyRows
          .map((row) => row['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();

      final units = propertyIds.isEmpty
          ? <Map<String, dynamic>>[]
          : List<Map<String, dynamic>>.from(
              await _supabase
                  .from('units')
                  .select('id,property_id,unit_number,monthly_rent,rent,status')
                  .inFilter('property_id', propertyIds),
            );

      final breakdown = <Map<String, dynamic>>[];
      for (final property in propertyRows) {
        final id = property['id']?.toString() ?? '';
        final propertyUnits = units.where((unit) => unit['property_id']?.toString() == id).toList();
        final rent = propertyUnits.fold<double>(
          0,
          (sum, unit) => sum + _unitRent(unit),
        );
        final unitBreakdown = propertyUnits.map((unit) => {
          'unit_number': unit['unit_number']?.toString() ?? 'Unit',
          'monthly_rent': _unitRent(unit),
          'status': unit['status']?.toString() ?? 'unknown',
        }).toList();

        breakdown.add({
          'id': id,
          'name': property['name']?.toString() ?? 'Property',
          'unit_count': propertyUnits.length,
          'monthly_rent': rent,
          'units': unitBreakdown,
        });
      }

      final paymentRows = await _supabase
          .from('owner_subscription_payments')
          .select('id,amount,amount_applied,credit_generated,status,reference,receipt_number,paid_at,created_at')
          .eq('owner_id', user.id)
          .order('created_at', ascending: false)
          .limit(20);

      final legacyPaymentRows = await _supabase
          .from('subscription_payments')
          .select('id,amount,status,reference,paid_at,created_at')
          .eq('owner_id', user.id)
          .order('created_at', ascending: false)
          .limit(20);

      if (!mounted) return;
      setState(() {
        _subscription = Map<String, dynamic>.from(subscriptionResponse);
        _properties = breakdown;
        _payments = List<Map<String, dynamic>>.from(paymentRows);
        _legacyPayments = List<Map<String, dynamic>>.from(legacyPaymentRows);
        _amountController.text = _suggestedPayment.toStringAsFixed(2).replaceFirst(RegExp(r'\.00
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _payNow() async {
    if (_paying) return;
    final amount = double.tryParse(_amountController.text.trim().replaceAll(',', ''));
    if (amount == null || !amount.isFinite || amount <= 0) {
      _showMessage('Enter a valid payment amount greater than zero.');
      return;
    }

    setState(() => _paying = true);
    try {
      final response = await _supabase.functions.invoke(
        'initialize-owner-subscription-payment',
        body: {'amount': amount},
      );
      final data = response.data;
      if (data is! Map || data['success'] != true) {
        throw Exception(data is Map
            ? (data['error']?.toString() ?? 'Could not start payment.')
            : 'Unexpected response from the payment service.');
      }

      final checkoutUrl = Uri.tryParse(data['authorization_url']?.toString() ?? '');
      if (checkoutUrl == null || !checkoutUrl.hasScheme) {
        throw Exception('Paystack did not return a valid checkout link.');
      }

      final launched = await launchUrl(checkoutUrl, mode: LaunchMode.externalApplication);
      if (!launched) throw Exception('Could not open Paystack checkout on this device.');
      if (mounted) _showMessage('Complete payment in Paystack. JUMAA updates your account after the payment is verified.');
    } catch (error) {
      if (mounted) _showMessage(error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _summaryTile(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant))),
          Text(value, style: TextStyle(fontWeight: FontWeight.w800, color: valueColor)),
        ],
      ),
    );
  }

  Widget _propertyCard(Map<String, dynamic> property) {
    final units = List<Map<String, dynamic>>.from(
      (property['units'] as List?) ?? const [],
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: ExpansionTile(
        leading: const CircleAvatar(child: Icon(Icons.apartment_outlined)),
        title: Text(
          property['name']?.toString() ?? 'Property',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text('${property['unit_count']} rentable units'),
        trailing: Text(
          _money(property['monthly_rent']),
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        children: units.map((unit) => ListTile(
          dense: true,
          title: Text('Unit ${unit['unit_number']}'),
          subtitle: Text((unit['status'] ?? 'unknown').toString()),
          trailing: Text(
            _money(unit['monthly_rent']),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        )).toList(),
      ),
    );
  }

  Widget _paymentCard(Map<String, dynamic> payment) {
    final status = payment['status']?.toString().toLowerCase() ?? 'pending';
    final paidAt = payment['paid_at'] ?? payment['created_at'];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(
          status == 'success' ? Icons.check_circle_outline : Icons.receipt_long_outlined,
          color: status == 'success' ? Colors.green : null,
        ),
        title: Text(_money(payment['amount']), style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text([
          status.toUpperCase(),
          if (payment['receipt_number'] != null) 'Receipt ${payment['receipt_number']}',
          _date(paidAt),
        ].join(' • ')),
        trailing: Text(
          status == 'success' ? 'Applied ${_money(payment['amount_applied'])}' : 'View',
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rawStatus = _subscription?['status']?.toString().toLowerCase() ?? '';
    final temporaryAccessUntil = DateTime.tryParse(
      _subscription?['temporary_access_until']?.toString() ?? '',
    );
    final hasTemporaryAccess = rawStatus == 'suspended' &&
        temporaryAccessUntil != null &&
        temporaryAccessUntil.isAfter(DateTime.now());
    final status = hasTemporaryAccess
        ? 'TEMPORARY ACCESS'
        : rawStatus.isEmpty
            ? '—'
            : rawStatus.toUpperCase();
    final hasUpcomingChange = _upcomingFee != _currentFee ||
        _number(_subscription?['upcoming_monthly_rent']) != _number(_subscription?['current_monthly_rent']);

    return Scaffold(
      appBar: AppBar(
        title: const Text('JUMAA Subscription'),
        actions: [
          IconButton(tooltip: 'Refresh subscription', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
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
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Expanded(child: Text('Owner account subscription', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900))),
                                  Chip(label: Text(status)),
                                ],
                              ),
                              _summaryTile('Combined monthly rental value', _money(_subscription?['current_monthly_rent'])),
                              _summaryTile('Current monthly subscription', _money(_subscription?['current_monthly_fee'])),
                              _summaryTile('Available advance credit', _money(_credit), valueColor: Colors.green),
                              if (_legacyCreditPending > 0)
                                _summaryTile(
                                  'Previous subscription credit awaiting review',
                                  _money(_legacyCreditPending),
                                  valueColor: Colors.orange,
                                ),
                              _summaryTile('Outstanding balance', _money(_outstanding), valueColor: _outstanding > 0 ? Colors.red : Colors.green),
                              _summaryTile('Amount due now', _money(_amountDue), valueColor: _amountDue > 0 ? Colors.red : Colors.green),
                              _summaryTile('Next expected payment', _money(_nextExpectedPayment)),
                              _summaryTile('Next renewal date', _date(_subscription?['next_payment_at'])),
                              if (hasTemporaryAccess)
                                _summaryTile(
                                  'Temporary full access until',
                                  _date(_subscription?['temporary_access_until']),
                                  valueColor: Colors.orange,
                                ),
                              if (hasUpcomingChange) ...[
                                const Divider(),
                                Text('Upcoming subscription change', style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.primary)),
                                _summaryTile('New combined monthly rental value', _money(_subscription?['upcoming_monthly_rent'])),
                                _summaryTile('New monthly subscription', _money(_subscription?['upcoming_monthly_fee'])),
                                Text(
                                  'The new amount takes effect at your next renewal. Your current paid period is unchanged.',
                                  style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Make a subscription payment', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                              const SizedBox(height: 6),
                              Text(
                                'Pay the exact amount due, make a partial payment, or pay extra. Any verified extra amount stays as advance credit for your next renewal.',
                                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _amountController,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(
                                  labelText: 'Amount to pay (KSh)',
                                  prefixText: 'KSh ',
                                  border: const OutlineInputBorder(),
                                  helperText: 'Suggested amount: ${_money(_suggestedPayment)}',
                                ),
                              ),
                              const SizedBox(height: 12),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                  onPressed: _paying ? null : _payNow,
                                  icon: _paying
                                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                      : const Icon(Icons.lock_outline),
                                  label: Text(_paying ? 'Opening Paystack…' : 'Pay Now'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text('Properties included in this subscription', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                      const SizedBox(height: 8),
                      if (_properties.isEmpty)
                        const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('No properties are currently linked to this owner account.')))
                      else
                        ..._properties.map(_propertyCard),
                      const SizedBox(height: 12),
                      Text('Payment history', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                      const SizedBox(height: 8),
                      if (_payments.isEmpty)
                        const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('No owner-account subscription payments yet.')))
                      else
                        ..._payments.map(_paymentCard),
                      if (_legacyPayments.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text('Previous property subscription payments', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                        const SizedBox(height: 8),
                        ..._legacyPayments.map((payment) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: const Icon(Icons.history),
                            title: Text(_money(payment['amount']), style: const TextStyle(fontWeight: FontWeight.w800)),
                            subtitle: Text('${(payment['status'] ?? 'unknown').toString().toUpperCase()} • ${_date(payment['paid_at'] ?? payment['created_at'])}'),
                            trailing: const Text('Previous', style: TextStyle(fontSize: 11)),
                          ),
                        )),
                      ],
                    ],
                  ),
                ),
    );
  }
}
), '');
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _payNow() async {
    if (_paying) return;
    final amount = double.tryParse(_amountController.text.trim().replaceAll(',', ''));
    if (amount == null || !amount.isFinite || amount <= 0) {
      _showMessage('Enter a valid payment amount greater than zero.');
      return;
    }

    setState(() => _paying = true);
    try {
      final response = await _supabase.functions.invoke(
        'initialize-owner-subscription-payment',
        body: {'amount': amount},
      );
      final data = response.data;
      if (data is! Map || data['success'] != true) {
        throw Exception(data is Map
            ? (data['error']?.toString() ?? 'Could not start payment.')
            : 'Unexpected response from the payment service.');
      }

      final checkoutUrl = Uri.tryParse(data['authorization_url']?.toString() ?? '');
      if (checkoutUrl == null || !checkoutUrl.hasScheme) {
        throw Exception('Paystack did not return a valid checkout link.');
      }

      final launched = await launchUrl(checkoutUrl, mode: LaunchMode.externalApplication);
      if (!launched) throw Exception('Could not open Paystack checkout on this device.');
      if (mounted) _showMessage('Complete payment in Paystack. JUMAA updates your account after the payment is verified.');
    } catch (error) {
      if (mounted) _showMessage(error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _summaryTile(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant))),
          Text(value, style: TextStyle(fontWeight: FontWeight.w800, color: valueColor)),
        ],
      ),
    );
  }

  Widget _propertyCard(Map<String, dynamic> property) {
    final units = List<Map<String, dynamic>>.from(
      (property['units'] as List?) ?? const [],
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: ExpansionTile(
        leading: const CircleAvatar(child: Icon(Icons.apartment_outlined)),
        title: Text(
          property['name']?.toString() ?? 'Property',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text('${property['unit_count']} rentable units'),
        trailing: Text(
          _money(property['monthly_rent']),
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        children: units.map((unit) => ListTile(
          dense: true,
          title: Text('Unit ${unit['unit_number']}'),
          subtitle: Text((unit['status'] ?? 'unknown').toString()),
          trailing: Text(
            _money(unit['monthly_rent']),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        )).toList(),
      ),
    );
  }

  Widget _paymentCard(Map<String, dynamic> payment) {
    final status = payment['status']?.toString().toLowerCase() ?? 'pending';
    final paidAt = payment['paid_at'] ?? payment['created_at'];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(
          status == 'success' ? Icons.check_circle_outline : Icons.receipt_long_outlined,
          color: status == 'success' ? Colors.green : null,
        ),
        title: Text(_money(payment['amount']), style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text([
          status.toUpperCase(),
          if (payment['receipt_number'] != null) 'Receipt ${payment['receipt_number']}',
          _date(paidAt),
        ].join(' • ')),
        trailing: Text(
          status == 'success' ? 'Applied ${_money(payment['amount_applied'])}' : 'View',
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = _subscription?['status']?.toString().toUpperCase() ?? '—';
    final hasUpcomingChange = _upcomingFee != _currentFee ||
        _number(_subscription?['upcoming_monthly_rent']) != _number(_subscription?['current_monthly_rent']);

    return Scaffold(
      appBar: AppBar(
        title: const Text('JUMAA Subscription'),
        actions: [
          IconButton(tooltip: 'Refresh subscription', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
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
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Expanded(child: Text('Owner account subscription', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900))),
                                  Chip(label: Text(status)),
                                ],
                              ),
                              _summaryTile('Combined monthly rental value', _money(_subscription?['current_monthly_rent'])),
                              _summaryTile('Current monthly subscription', _money(_subscription?['current_monthly_fee'])),
                              _summaryTile('Available advance credit', _money(_credit), valueColor: Colors.green),
                              if (_legacyCreditPending > 0)
                                _summaryTile(
                                  'Previous subscription credit awaiting review',
                                  _money(_legacyCreditPending),
                                  valueColor: Colors.orange,
                                ),
                              _summaryTile('Outstanding balance', _money(_outstanding), valueColor: _outstanding > 0 ? Colors.red : Colors.green),
                              _summaryTile('Next renewal date', _date(_subscription?['next_payment_at'])),
                              if (hasUpcomingChange) ...[
                                const Divider(),
                                Text('Upcoming subscription change', style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.primary)),
                                _summaryTile('New combined monthly rental value', _money(_subscription?['upcoming_monthly_rent'])),
                                _summaryTile('New monthly subscription', _money(_subscription?['upcoming_monthly_fee'])),
                                Text(
                                  'The new amount takes effect at your next renewal. Your current paid period is unchanged.',
                                  style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Make a subscription payment', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                              const SizedBox(height: 6),
                              Text(
                                'Pay the exact amount due, make a partial payment, or pay extra. Any verified extra amount stays as advance credit for your next renewal.',
                                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _amountController,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(
                                  labelText: 'Amount to pay (KSh)',
                                  prefixText: 'KSh ',
                                  border: const OutlineInputBorder(),
                                  helperText: 'Suggested amount: ${_money(_amountDue)}',
                                ),
                              ),
                              const SizedBox(height: 12),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                  onPressed: _paying ? null : _payNow,
                                  icon: _paying
                                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                      : const Icon(Icons.lock_outline),
                                  label: Text(_paying ? 'Opening Paystack…' : 'Pay Now'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text('Properties included in this subscription', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                      const SizedBox(height: 8),
                      if (_properties.isEmpty)
                        const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('No properties are currently linked to this owner account.')))
                      else
                        ..._properties.map(_propertyCard),
                      const SizedBox(height: 12),
                      Text('Payment history', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                      const SizedBox(height: 8),
                      if (_payments.isEmpty)
                        const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('No owner-account subscription payments yet.')))
                      else
                        ..._payments.map(_paymentCard),
                      if (_legacyPayments.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text('Previous property subscription payments', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                        const SizedBox(height: 8),
                        ..._legacyPayments.map((payment) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: const Icon(Icons.history),
                            title: Text(_money(payment['amount']), style: const TextStyle(fontWeight: FontWeight.w800)),
                            subtitle: Text('${(payment['status'] ?? 'unknown').toString().toUpperCase()} • ${_date(payment['paid_at'] ?? payment['created_at'])}'),
                            trailing: const Text('Previous', style: TextStyle(fontSize: 11)),
                          ),
                        )),
                      ],
                    ],
                  ),
                ),
    );
  }
}
