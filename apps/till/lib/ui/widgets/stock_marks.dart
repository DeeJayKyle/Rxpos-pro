import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../nav.dart';
import '../stock/medicines_page.dart' show medicineToOpenProvider;
import '../theme.dart';

/// Expiry shading everywhere a date shows: red under 3 months (and expired), amber under 6, green over a year.
/// Between 6 and 12 months it stays plain.
Color expiryTone(String? expiry, String today) {
  if (expiry == null) return Palette.ink;
  final days = DateTime.parse(expiry).difference(DateTime.parse(today)).inDays;
  if (days < 91) return Palette.bad;
  if (days < 183) return Palette.amber;
  if (days > 365) return Palette.good;
  return Palette.ink;
}

/// How much is left against the reorder level: a thin bar under the figure, full at twice the level, with a mark at
/// the level itself. Red when out, amber at or under the level, green above it.
class StockBar extends StatelessWidget {
  const StockBar({super.key, required this.stock, required this.reorderLevel, required this.label});
  final int stock;
  final int reorderLevel;
  final String label;

  @override
  Widget build(BuildContext context) {
    final level = reorderLevel <= 0 ? 1 : reorderLevel;
    final share = (stock / (level * 2)).clamp(0.0, 1.0);
    final tone = stock <= 0 ? Palette.bad : (stock <= reorderLevel ? Palette.amber : Palette.good);
    return Tooltip(
      message: reorderLevel <= 0 ? 'No reorder level set' : 'Reorder at $reorderLevel',
      waitDuration: const Duration(milliseconds: 600),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, color: stock <= 0 ? Palette.bad : Palette.ink)),
        const SizedBox(height: 4),
        SizedBox(
          width: 72,
          height: 4,
          child: CustomPaint(painter: _Bar(share, tone, Palette.line, Palette.quiet)),
        ),
      ]),
    );
  }
}

class _Bar extends CustomPainter {
  _Bar(this.share, this.tone, this.track, this.mark);
  final double share;
  final Color tone, track, mark;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(size.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, r), Paint()..color = track);
    if (share > 0) canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, size.width * share, size.height), r), Paint()..color = tone);
    // the reorder level sits at the middle
    canvas.drawRect(Rect.fromLTWH(size.width / 2 - 0.75, -1.5, 1.5, size.height + 3), Paint()..color = mark);
  }

  @override
  bool shouldRepaint(_Bar old) => old.share != share || old.tone != tone || old.track != track;
}

/// A medicine's batches in a panel on the right: batch, expiry (shaded), how many and the cost of each.
Future<void> showBatches(BuildContext context, WidgetRef ref, {required String productId, required String name}) => showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close batches',
      barrierColor: Colors.black.withValues(alpha: 0.12),
      transitionDuration: Motion.of(context, const Duration(milliseconds: 200)),
      pageBuilder: (_, _, _) => Align(alignment: Alignment.centerRight, child: _Batches(productId: productId, name: name)),
      transitionBuilder: (_, a, _, child) => SlideTransition(
        position: Tween(begin: const Offset(0.25, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Motion.curve)),
        child: FadeTransition(opacity: a, child: child),
      ),
    );

class _Batches extends ConsumerWidget {
  const _Batches({required this.productId, required this.name});
  final String productId;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final batches = Medicines(ref.watch(databaseProvider)).batches(productId);
    final today = dayOf(ref.watch(clockProvider)());
    final total = batches.fold(0, (a, b) => a + b.qty);
    final month = DateFormat('d MMM yyyy');
    return Material(
      color: Palette.page,
      elevation: 12,
      child: SizedBox(
        width: 420,
        height: double.infinity,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 12, 4),
            child: Row(children: [
              Expanded(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600))),
              IconButton(tooltip: 'Close · Esc', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text('$total in stock · ${batches.length == 1 ? '1 batch' : '${batches.length} batches'}, the first to expire sells first',
                style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
          ),
          const SizedBox(height: 10),
          const Divider(),
          Expanded(
            child: batches.isEmpty
                ? Center(child: Text('No stock. Receive a delivery to add a batch.', style: TextStyle(color: Palette.quiet)))
                : ListView(padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8), children: [
                    for (final b in batches)
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
                        child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(b.batchNo.isEmpty ? 'No batch number' : b.batchNo, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500)),
                              Text(b.expiry == null ? 'No expiry' : 'Expires ${month.format(DateTime.parse(b.expiry!))}',
                                  style: TextStyle(fontSize: 14.5, color: expiryTone(b.expiry, today))),
                            ]),
                          ),
                          Text('${b.qty}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                          SizedBox(width: 90, child: Text('@ ${shillings(b.cost)}', textAlign: TextAlign.right, style: TextStyle(fontSize: 14.5, color: Palette.quiet))),
                        ]),
                      ),
                  ]),
          ),
          if (mayOpen(ref.read(sessionProvider), 'stock.medicines'))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    ref.read(medicineToOpenProvider.notifier).set(productId);
                    ref.read(pageProvider.notifier).open('stock.medicines');
                  },
                  child: const Text('Open in Medicines and prices'),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
