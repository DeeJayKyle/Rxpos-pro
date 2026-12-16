import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../print/a4.dart';
import '../../print/papers_pdf.dart';
import '../widgets/a4_out.dart';
import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/quotes.dart';
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';

/// Sell > Sales > Proformas: every quotation, with print, sell and cancel.
class QuotesPage extends ConsumerStatefulWidget {
  const QuotesPage({super.key});
  @override
  ConsumerState<QuotesPage> createState() => _QuotesPageState();
}

class _QuotesPageState extends ConsumerState<QuotesPage> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _say(String text) => notify(context, text);

  void _sell(QuoteSummary q) {
    if (ref.read(cartProvider).isNotEmpty) {
      _say('Finish or hold the sale on the till first (Alt+H holds it)');
      return;
    }
    final today = dayOf(ref.read(clockProvider)());
    try {
      final cart = Quotes(ref.read(databaseProvider))
          .toCart(q.id, today: today, current: (id) => ref.read(catalogProvider).byId(id, today));
      ref.read(cartProvider.notifier).set(cart);
      ref.read(pageProvider.notifier).open('sell.till');
      _say(q.expiredOn(today)
          ? '${q.number} has expired, so it is on the till at today\'s prices'
          : '${q.number} is on the till at the quoted prices. Take payment to sell it.');
    } on QuoteRefused catch (e) {
      _say(e.message);
    }
  }

  /// A proforma made at another till: what it holds. It is sold or changed at the till that made it.
  void _view(QuoteSummary q) {
    showGlass<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Proforma ${q.number}'),
        content: SizedBox(
          width: 520,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Made at another till${q.userName.isEmpty ? '' : ' by ${q.userName}'} · ${q.customer ?? 'Walk-in'}',
                style: TextStyle(fontSize: 15, color: Palette.quiet)),
            const SizedBox(height: 12),
            for (final (name, qty, price) in q.lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Expanded(child: Text(name, style: const TextStyle(fontSize: 15.5))),
                  Text('$qty × ${shillings(price)}', style: const TextStyle(fontSize: 15.5)),
                ]),
              ),
            const Divider(),
            Align(alignment: Alignment.centerRight, child: Text('UGX ${shillings(q.total)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
            const SizedBox(height: 8),
            Text(q.status == 'sold' ? 'Sold as ${q.saleNumber ?? 'a sale'}.' : 'It is sold at the till that made it.',
                style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
      ),
    );
  }

  Future<void> _cancel(QuoteSummary q) async {
    final ok = await showGlass<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Cancel ${q.number}?'),
        content: const Text('It stays in the list as cancelled and can no longer be sold.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: Palette.bad), onPressed: () => Navigator.pop(c, true), child: const Text('Cancel the proforma')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      Quotes(ref.read(databaseProvider)).cancel(q.id, ref.read(sessionProvider), now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
    } on QuoteRefused catch (e) {
      _say(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final quotes = Quotes(ref.watch(databaseProvider)).list(query: _search.text);
    final today = dayOf(ref.watch(clockProvider)());
    final open = quotes.where((q) => q.status == 'open' && !q.expiredOn(today)).toList();
    final date = DateFormat('d MMM, HH:mm');
    final head = TextStyle(fontSize: 15, color: Palette.quiet);
    String until(String d) => DateFormat('d MMM').format(DateTime.parse(d));
    return PageFrame(
      title: 'Proformas',
      trailing: Row(children: [
        Text('${open.length} open · UGX ${shillings(open.fold(0, (a, q) => a + q.total))}', style: const TextStyle(fontSize: 17)),
        const SizedBox(width: 20),
        SizedBox(
          width: 320,
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Number or customer',
              prefixIcon: const Icon(Icons.search),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ),
      ]),
      child: Sideways(width: 1080, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            SizedBox(width: 140, child: Text('Proforma', style: head)),
            SizedBox(width: 130, child: Text('Made', style: head)),
            Expanded(child: Text('Customer', style: head)),
            SizedBox(width: 60, child: Text('Items', style: head)),
            SizedBox(width: 180, child: Text('Status', style: head)),
            SizedBox(width: 110, child: Text('UGX', textAlign: TextAlign.right, style: head)),
            const SizedBox(width: 280),
          ]),
        ),
        const Divider(),
        Expanded(
          child: quotes.isEmpty
              ? Center(
                  child: Text('No proformas yet. On the till, F10 saves the sale as a proforma.',
                      style: TextStyle(fontSize: 16, color: Palette.quiet)))
              : ListView.builder(
                  itemCount: quotes.length,
                  itemExtent: 56,
                  itemBuilder: (_, i) {
                    final q = quotes[i];
                    final expired = q.expiredOn(today);
                    final (status, colour) = switch (q.status) {
                      'sold' => ('Sold as ${q.saleNumber ?? ''}', Palette.good),
                      'cancelled' => ('Cancelled', Palette.quiet),
                      _ when q.elsewhere => ('Open · another till', Palette.ink),
                      _ => expired ? ('Expired ${until(q.validUntil)}', Palette.bad) : ('Open until ${until(q.validUntil)}', Palette.ink),
                    };
                    return Container(
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
                      child: Row(children: [
                        SizedBox(width: 140, child: Text(q.number, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
                        SizedBox(width: 130, child: Text(date.format(q.at), style: const TextStyle(fontSize: 15.5))),
                        Expanded(child: Text(q.customer ?? 'Walk-in', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5))),
                        SizedBox(width: 60, child: Text('${q.items}', style: const TextStyle(fontSize: 15.5))),
                        SizedBox(width: 180, child: Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, color: colour))),
                        SizedBox(width: 110, child: Text(shillings(q.total), textAlign: TextAlign.right, style: const TextStyle(fontSize: 16))),
                        SizedBox(
                          width: 280,
                          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                            if (q.elsewhere) TextButton(onPressed: () => _view(q), child: const Text('View')) else ...[
                            IconButton(
                              tooltip: 'Print',
                              icon: const Icon(Icons.print_outlined),
                              onPressed: () async {
                                final o = await ref.read(printJobsProvider).quote(q.id);
                                _say(o.message);
                              },
                            ),
                            IconButton(
                              tooltip: 'A4 proforma',
                              icon: const Icon(Icons.description_outlined),
                              onPressed: () {
                                final db = ref.read(databaseProvider);
                                final doc = QuoteDoc.load(db, q.id);
                                if (doc == null) return;
                                openA4(context, ref, folder: 'proformas', file: 'proforma-${q.number}.pdf', what: 'Proforma ${q.number}',
                                    make: () => quotationPdf(doc, readA4Style(db)));
                              },
                            ),
                            if (q.status == 'open') ...[
                              TextButton(onPressed: () => _cancel(q), child: const Text('Cancel')),
                              const SizedBox(width: 4),
                              Tooltip(
                                message: expired ? 'Expired: it goes on the till at today\'s prices' : 'Put it on the till at the quoted prices',
                                child: OutlinedButton(onPressed: () => _sell(q), child: const Text('Sell')),
                              ),
                            ],
                            ],
                          ]),
                        ),
                      ]),
                    );
                  },
                ),
        ),
      ])),
    );
  }
}
