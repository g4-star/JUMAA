import 'package:material_ui/material_ui.dart';

Future<List<double>?> showUnitRentEntryDialog(
  BuildContext context, {
  required int unitCount,
}) async {
  if (unitCount < 1 || unitCount > 500) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Enter between 1 and 500 units.')),
    );
    return null;
  }

  final controllers = List.generate(unitCount, (_) => TextEditingController());
  String? error;

  try {
    return await showDialog<List<double>>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Enter monthly rent for each unit'),
          content: SizedBox(
            width: 420,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 460),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Every rentable unit must have its own monthly rent. Vacant units are included in the JUMAA subscription calculation.',
                    style: TextStyle(fontSize: 12, height: 1.4),
                  ),
                  const SizedBox(height: 12),
                  if (error != null) ...[
                    Text(error!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                    const SizedBox(height: 8),
                  ],
                  Expanded(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: unitCount,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) => TextField(
                        controller: controllers[index],
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: 'Unit ${index + 1} monthly rent',
                          prefixText: 'KSh ',
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('CANCEL'),
            ),
            FilledButton(
              onPressed: () {
                final values = <double>[];
                for (var index = 0; index < controllers.length; index++) {
                  final value = double.tryParse(controllers[index].text.trim().replaceAll(',', ''));
                  if (value == null || !value.isFinite || value <= 0) {
                    setDialogState(() {
                      error = 'Enter a valid monthly rent greater than zero for every unit.';
                    });
                    return;
                  }
                  values.add(value);
                }
                Navigator.pop(dialogContext, values);
              },
              child: const Text('SAVE UNIT RENTS'),
            ),
          ],
        ),
      ),
    );
  } finally {
    for (final controller in controllers) {
      controller.dispose();
    }
  }
}
