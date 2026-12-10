import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class OwnerRentSetupPage extends StatefulWidget {
  const OwnerRentSetupPage({super.key});

  @override
  State<OwnerRentSetupPage> createState() => _OwnerRentSetupPageState();
}

class _OwnerRentSetupPageState extends State<OwnerRentSetupPage> {
  final SupabaseClient _supabase = Supabase.instance.client;
  final Map<String, TextEditingController> _controllers = {};
  List<Map<String, dynamic>> _units = [];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  double _number(dynamic value) =>
      double.tryParse(value?.toString() ?? '') ?? 0;

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) throw Exception('Please sign in again.');
      final properties = await _supabase
          .from('properties')
          .select('id,name')
          .eq('owner_id', user.id);
      final propertyRows = List<Map<String, dynamic>>.from(properties);
      final propertyNames = {
        for (final property in propertyRows)
          property['id'].toString(): property['name']?.toString() ?? 'Property',
      };
      final propertyIds = propertyNames.keys.toList();

      List<Map<String, dynamic>> unitRows = [];
      if (propertyIds.isNotEmpty) {
        final rows = await _supabase
            .from('units')
            .select('id,property_id,unit_number,unit_type,monthly_rent')
            .inFilter('property_id', propertyIds)
            .order('property_id')
            .order('unit_number');
        unitRows = List<Map<String, dynamic>>.from(rows);
      }

      for (final controller in _controllers.values) {
        controller.dispose();
      }
      _controllers.clear();
      for (final unit in unitRows) {
        final id = unit['id'].toString();
        final rent = _number(unit['monthly_rent']);
        _controllers[id] = TextEditingController(
          text: rent > 0 ? rent.toStringAsFixed(0) : '',
        );
        unit['property_name'] =
            propertyNames[unit['property_id']?.toString()] ?? 'Property';
      }

      if (!mounted) return;
      setState(() {
        _units = unitRows;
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

  Future<void> _saveAll() async {
    if (_saving || _units.isEmpty) return;
    final updates = <Map<String, dynamic>>[];
    for (final unit in _units) {
      final id = unit['id'].toString();
      final value = double.tryParse(_controllers[id]?.text.trim() ?? '');
      if (value == null || value <= 0) {
        _message(
          'Enter a monthly rent greater than KSh 0 for every unit before saving.',
          error: true,
        );
        return;
      }
      updates.add({'unit_id': id, 'monthly_rent': value});
    }

    setState(() => _saving = true);
    try {
      await _supabase.rpc(
        'update_jumaa_owner_unit_rents',
        params: {'p_updates': updates},
      );
      if (!mounted) return;
      _message('All unit rents were saved. JUMAA has recalculated your upcoming subscription.');
      Navigator.of(context).pop(true);
    } catch (error) {
      _message('Could not save unit rents: $error', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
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

  @override
  Widget build(BuildContext context) {
    final missing = _units.where((unit) {
      final value = _number(unit['monthly_rent']);
      return value <= 0;
    }).length;

    return Scaffold(
      appBar: AppBar(title: const Text('Review Unit Rents')),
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
                        FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Try again')),
                      ],
                    ),
                  ),
                )
              : _units.isEmpty
                  ? const Center(child: Text('No units were found under your owner account.'))
                  : Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                          child: Card(
                            elevation: 0,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                children: [
                                  Icon(
                                    missing > 0 ? Icons.info_outline : Icons.check_circle_outline,
                                    color: missing > 0 ? Colors.orange : Colors.green,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      missing > 0
                                          ? '$missing of ${_units.length} units still need a monthly rent amount. JUMAA will not calculate a new subscription from incomplete data.'
                                          : 'All ${_units.length} units have monthly rent recorded.',
                                      style: const TextStyle(fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                            itemCount: _units.length,
                            itemBuilder: (context, index) {
                              final unit = _units[index];
                              final id = unit['id'].toString();
                              return Card(
                                elevation: 0,
                                margin: const EdgeInsets.only(bottom: 10),
                                child: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        unit['property_name']?.toString() ?? 'Property',
                                        style: const TextStyle(fontWeight: FontWeight.w800),
                                      ),
                                      Text(
                                        '${unit['unit_number'] ?? 'Unit'} • ${unit['unit_type'] ?? 'Unit'}',
                                        style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                                      ),
                                      const SizedBox(height: 10),
                                      TextField(
                                        controller: _controllers[id],
                                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                        decoration: const InputDecoration(
                                          labelText: 'Monthly rent (KSh)',
                                          border: OutlineInputBorder(),
                                          prefixText: 'KSh ',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        SafeArea(
                          top: false,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: _saving ? null : _saveAll,
                                icon: _saving
                                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                    : const Icon(Icons.save_outlined),
                                label: Text(_saving ? 'Saving rents...' : 'Save all unit rents'),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
    );
  }
}
