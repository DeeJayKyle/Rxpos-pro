import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../../core/money.dart';

/// Finds a medicine by name or barcode and hands it back.
class MedicineFinder extends ConsumerWidget {
  const MedicineFinder({super.key, required this.onPick, this.width = 520});
  final ValueChanged<ProductRow> onPick;
  final double width;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meds = Medicines(ref.watch(databaseProvider));
    return Autocomplete<ProductRow>(
      displayStringForOption: (_) => '',
      optionsBuilder: (v) => v.text.trim().length < 2 ? const <ProductRow>[] : meds.list(query: v.text).take(8),
      onSelected: onPick,
      fieldViewBuilder: (context, controller, focus, submit) => SizedBox(
        width: width,
        child: TextField(
          controller: controller,
          focusNode: focus,
          onSubmitted: (_) => submit(),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Add a medicine: type its name or scan its barcode',
            prefixIcon: const Icon(Icons.add_box_outlined),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
      ),
      optionsViewBuilder: (context, select, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: width,
            child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
              for (final p in options)
                ListTile(
                  dense: true,
                  title: Text(p.name, style: const TextStyle(fontSize: 15.5)),
                  subtitle: Text('${units(p.stock, p.unit)} in stock'),
                  onTap: () => select(p),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
