import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/rxpos_records.dart';
import '../../state/app_state.dart';

/// This till or all the pharmacy's tills, for the sales reports: null until someone picks, which means all tills.
class TillsChoice extends Notifier<bool?> {
  @override
  bool? build() => null;
  void set(bool all) => state = all;
}

final tillsChoiceProvider = NotifierProvider<TillsChoice, bool?>(TillsChoice.new);

/// Whether sales from the pharmacy's other tills and devices are kept here.
final hasOtherTillsProvider = Provider<bool>((ref) {
  ref.watch(dataVersionProvider);
  return RxposRecords(ref.watch(databaseProvider)).hasOtherSales;
});

/// Whether the sales reports count every till: yes by default when there are other tills, unless "This till" is picked.
final allTillsProvider = Provider<bool>((ref) => ref.watch(hasOtherTillsProvider) && (ref.watch(tillsChoiceProvider) ?? true));

/// "This till / All tills", shown only when the pharmacy has other tills whose sales are here. One choice for every
/// report. A till's cash-up and day close are always its own.
class TillsSwitch extends ConsumerWidget {
  const TillsSwitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(hasOtherTillsProvider)) return const SizedBox.shrink();
    final all = ref.watch(allTillsProvider);
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: SegmentedButton<bool>(
        key: const Key('tills-switch'),
        segments: const [
          ButtonSegment(value: false, label: Text('This till'), icon: Icon(Icons.point_of_sale, size: 18)),
          ButtonSegment(value: true, label: Text('All tills'), icon: Icon(Icons.storefront_outlined, size: 18)),
        ],
        selected: {all},
        showSelectedIcon: false,
        onSelectionChanged: (s) => ref.read(tillsChoiceProvider.notifier).set(s.first),
      ),
    );
  }
}
