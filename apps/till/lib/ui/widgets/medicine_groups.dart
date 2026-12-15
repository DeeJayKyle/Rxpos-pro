import 'package:flutter/material.dart';

import '../../data/drug_class.dart';
import '../theme.dart';
import 'table.dart' show cellText, strongCell, quietCell;

/// A row of a medicine list that can be grouped (RxPOS src/medgroups.tsx): a medicine, or a group's heading that folds.
class Grouped<T> {
  const Grouped(this.row, {this.heading = '', this.count = 0, this.folded = false});
  final T? row;
  final String heading;
  final int count;
  final bool folded;
  bool get isHeading => row == null;
}

/// The rows to show for an order: no headings for 'name'; a folded group's medicines are left out.
List<Grouped<T>> groupedRows<T>(List<T> rows, String order, Set<String> folded, Groupable Function(T) of) => order == 'name'
    ? [for (final r in rows) Grouped<T>(r)]
    : [
        for (final (g, ps) in groupMedicines(rows, order, of)) ...[
          Grouped<T>(null, heading: g, count: ps.length, folded: folded.contains(g)),
          if (!folded.contains(g)) for (final p in ps) Grouped<T>(p),
        ],
      ];

/// Opens or folds a group, from a tap on its heading.
void toggleGroup(Set<String> folded, String g) => folded.contains(g) ? folded.remove(g) : folded.add(g);

/// The cells of a heading row: [lead] empty cells (a tick box column), a chevron, the group and its count, then [others]
/// empty cells.
List<Widget> headingCells(Grouped<Object?> g, int others, {int lead = 0}) => [
      for (var k = 0; k < lead; k++) const SizedBox(),
      Row(children: [
        AnimatedRotation(turns: g.folded ? -0.25 : 0, duration: const Duration(milliseconds: 150), child: const Icon(Icons.expand_more, size: 20)),
        const SizedBox(width: 6),
        Flexible(child: cellText(g.heading, style: strongCell)),
        const SizedBox(width: 6),
        cellText('(${g.count})', style: quietCell),
      ]),
      for (var k = 0; k < others; k++) const SizedBox(),
    ];

/// "Sort by: Name / Pharmacological class / Therapeutic area / Dosage form / Shelf".
class MedicineOrderPicker extends StatelessWidget {
  const MedicineOrderPicker({super.key, required this.value, required this.onChanged, this.exclude = const {}});
  final String value;
  final ValueChanged<String> onChanged;
  final Set<String> exclude;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Text('Sort by', style: TextStyle(fontSize: 15, color: Palette.quiet)),
        const SizedBox(width: 8),
        DropdownButton<String>(
          key: const Key('medicine-order'),
          value: value,
          underline: const SizedBox(),
          items: [
            for (final (k, label) in medicineOrders)
              if (!exclude.contains(k)) DropdownMenuItem(value: k, child: Text(label)),
          ],
          onChanged: (v) => onChanged(v ?? 'name'),
        ),
      ]);
}
