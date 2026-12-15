import 'package:flutter/material.dart';
import '../screen_size.dart';
import '../../core/device.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/catalog.dart';
import '../../state/app_state.dart';
import '../../state/cart.dart';
import '../nav.dart' show mayOpen;
import '../theme.dart';
import '../widgets/dimmable.dart';
import '../widgets/page_help_panel.dart';
import '../widgets/stock_marks.dart';
import '../widgets/tour.dart';
import 'till_page.dart';
import '../widgets/camera_scan.dart';

/// The left side of the till: price list switch, the search box, the results and the favourites.
class SearchArea extends ConsumerWidget {
  const SearchArea({
    super.key,
    required this.state,
    required this.cart,
    required this.today,
    required this.warnDays,
    required this.now,
  });

  final TillPageState state;
  final Cart cart;
  final String today;
  final int warnDays;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favourites = ref.watch(favouritesProvider);
    final results = state.results;
    final list = cart.priceList;
    final night = ref.watch(nightTillProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Text('Till', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
        IconButton(
          tooltip: 'Help with the till',
          visualDensity: VisualDensity.compact,
          iconSize: 20,
          onPressed: () => showPageHelp(context, ref, 'sell.till'),
          icon: const Icon(Icons.help_outline),
        ),
        // On a narrow screen the Retail/Wholesale switch shrinks to fit rather than push past the edge.
        Expanded(child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        // One click dims the till but the total and Pay, for late hours.
        IconButton(
          tooltip: night ? 'Night till is on: click to brighten the till' : 'Night till: dim everything but the total and Pay',
          onPressed: () => ref.read(nightTillProvider.notifier).toggle(),
          isSelected: night,
          icon: const Icon(Icons.bedtime_outlined),
          selectedIcon: Icon(Icons.bedtime, color: Palette.accent),
        ),
        const SizedBox(width: 6),
        Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: _PriceListSwitch(
          value: list,
          onChanged: (v) {
            state.setCart(cart.withPriceList(v));
            // POS – Retail and POS – Wholesale are two entries in the menu, as in the RxPOS apps: it follows.
            final to = v == PriceList.wholesale ? 'sell.wholesale' : 'sell.till';
            if (mayOpen(ref.read(sessionProvider), to)) ref.read(pageProvider.notifier).open(to);
            state.focusSearch();
          },
        ))),
        ])),
      ]),
      const SizedBox(height: 14),
      Expanded(child: Dimmable(dim: night, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TourTarget(id: 'search', child: TextField(
        controller: state.query,
        focusNode: state.searchFocus,
        autofocus: true,
        style: const TextStyle(fontSize: 19),
        decoration: InputDecoration(
          prefixIcon: Padding(
            padding: const EdgeInsets.only(left: 14, right: 8),
            child: Icon(Icons.search, size: 26, color: Palette.quiet),
          ),
          suffix: context.isCompact ? null : Text('Scan or type', style: TextStyle(fontSize: 15, color: Palette.quiet)),
          suffixIcon: Padding(padding: const EdgeInsets.only(right: 6), child: CameraScanButton(onCode: state.scannedCode)),
          hintText: 'Medicine name, generic name or barcode',
          hintStyle: TextStyle(fontSize: 17, color: Palette.faint),
          contentPadding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Palette.line, width: 1.5),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Palette.accent, width: 2.2),
          ),
        ),
      )),
      const SizedBox(height: 10),
      const _ResultsHeader(),
      Expanded(
        child: results.isEmpty
            ? _EmptyResults(typed: state.query.text, onAsked: () => state.noteAsked(name: state.query.text))
            : ListView.builder(
                itemCount: results.length,
                itemExtent: 78,
                itemBuilder: (_, i) => _ResultRow(
                  hit: results[i],
                  insteadOf: state.insteadOf[i],
                  price: results[i].price(list),
                  highlighted: i == state.highlight,
                  soon: expiresSoon(results[i].nextExpiry, now, warnDays),
                  today: today,
                  onTap: () => state.addProduct(results[i]),
                  onStock: results[i].kit != null ? null : () => showBatches(context, ref, productId: results[i].id, name: results[i].name),
                ),
              ),
      ),
      const Divider(),
      // The keyboard help is for a PC till; a touch screen has no Up, Down or Enter keys to learn.
      if (!onAndroid) Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text('Up and Down choose · Enter adds 1 · then type 5 and Enter to make it 5 · + and − change it',
            style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
      ),
      if (favourites.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text('Favourites', style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
        const SizedBox(height: 8),
        // On a phone or a short screen (a small tablet held sideways) the favourites keep to two lines and scroll,
        // so the search results keep their room.
        _ShortScroll(child: Wrap(spacing: 10, runSpacing: 8, children: [
          for (final f in favourites)
            ActionChip(
              label: Text(f.name, style: const TextStyle(fontSize: 15.5)),
              backgroundColor: Palette.page,
              side: BorderSide(color: Palette.line),
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              onPressed: () => state.addProduct(f),
            ),
        ])),
      ],
      ]))),
    ]);
  }
}

class _ShortScroll extends StatelessWidget {
  const _ShortScroll({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => MediaQuery.sizeOf(context).height >= 700 && !context.isCompact
      ? child
      : ConstrainedBox(constraints: const BoxConstraints(maxHeight: 104), child: SingleChildScrollView(child: child));
}

class _PriceListSwitch extends StatelessWidget {
  const _PriceListSwitch({required this.value, required this.onChanged});
  final PriceList value;
  final ValueChanged<PriceList> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget seg(PriceList v, String label) {
      final on = v == value;
      return GestureDetector(
        onTap: () => onChanged(v),
        child: AnimatedContainer(
          duration: Motion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 9),
          decoration: BoxDecoration(color: on ? Palette.accentSoft : Colors.transparent, borderRadius: BorderRadius.circular(8)),
          child: Text(label,
              style: TextStyle(fontSize: 16, fontWeight: on ? FontWeight.w600 : FontWeight.w400, color: on ? Palette.ink : Palette.quiet)),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(10)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [seg(PriceList.retail, 'Retail'), seg(PriceList.wholesale, 'Wholesale')]),
    );
  }
}

const _stockW = 80.0, _expiryW = 130.0, _priceW = 100.0;

/// The least width for the results as a table (name, stock, expiry, price); narrower, each result takes two lines.
const _tableW = 560.0;

class _ResultsHeader extends StatelessWidget {
  const _ResultsHeader();
  @override
  Widget build(BuildContext context) => ByWidth(least: _tableW, narrow: () => Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Row(children: [
            Expanded(child: Text('Medicine · stock · expiry', style: TextStyle(fontSize: 14, color: Palette.quiet))),
            Text('UGX', style: TextStyle(fontSize: 14, color: Palette.quiet)),
          ]),
        ), wide: () => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Row(children: [
          Expanded(child: Text('Medicine', style: TextStyle(fontSize: 15, color: Palette.quiet))),
          SizedBox(width: _stockW, child: Text('Stock', textAlign: TextAlign.right, style: TextStyle(fontSize: 15, color: Palette.quiet))),
          const SizedBox(width: 20),
          SizedBox(width: _expiryW, child: Text('Expiry', style: TextStyle(fontSize: 15, color: Palette.quiet))),
          SizedBox(width: _priceW, child: Text('UGX', textAlign: TextAlign.right, style: TextStyle(fontSize: 15, color: Palette.quiet))),
        ]),
      ));
}

class _ResultRow extends StatelessWidget {
  const _ResultRow(
      {required this.hit, required this.price, required this.highlighted, required this.soon, required this.today, required this.onTap, this.onStock, this.insteadOf});
  final ProductHit hit;

  /// The medicine that is out, when this row is offered in its place.
  final String? insteadOf;
  final String today;
  final VoidCallback? onStock; // its batches, in a side panel
  final int price;
  final bool highlighted;
  final bool soon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final out = hit.stock <= 0;
    return ByWidth(least: _tableW, narrow: () => _compact(out), wide: () => _wide(out));
  }

  Widget _wide(bool out) {
    return Container(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
      child: Material(
        color: highlighted ? Palette.accentWash : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.only(left: insteadOf == null ? 20 : 34, right: 20),
            child: Row(children: [
              if (insteadOf != null) ...[
                Icon(Icons.subdirectory_arrow_right, size: 20, color: Palette.good),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    if (hit.kit != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(color: Palette.accentSoft, borderRadius: BorderRadius.circular(6)),
                        child: Text('KIT', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Palette.accent)),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(hit.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: out ? Palette.quiet : Palette.ink)),
                    ),
                  ]),
                  const SizedBox(height: 3),
                  insteadOf == null
                      ? Text(hit.detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, color: Palette.quiet))
                      : Text('In stock instead of $insteadOf', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, color: Palette.good)),
                ]),
              ),
              SizedBox(
                width: _stockW,
                child: Tooltip(
                  message: onStock == null ? '' : 'Click for its batches',
                  waitDuration: const Duration(milliseconds: 600),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: onStock,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(out ? (hit.kit != null ? 'None' : 'Out') : hit.kit != null && hit.kit!.canMake == null ? 'Any' : '${hit.stock}',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                              fontSize: 17,
                              color: out ? Palette.warn : Palette.ink,
                              decoration: onStock == null ? null : TextDecoration.underline,
                              decorationColor: Palette.line,
                              decorationStyle: TextDecorationStyle.dotted)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 20),
              SizedBox(
                width: _expiryW,
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(out ? '—' : expiryLabel(hit.nextExpiry),
                      style: TextStyle(fontSize: 17, color: out ? Palette.quiet : (soon ? Palette.warn : expiryTone(hit.nextExpiry, today)))),
                  if (soon && !out) Text('Expires soon', style: TextStyle(fontSize: 14, color: Palette.warn)),
                ]),
              ),
              SizedBox(
                width: _priceW,
                child: Text(shillings(price),
                    textAlign: TextAlign.right, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

extension on _ResultRow {
  /// On a phone: the name over one line of stock and expiry, the price on the right. A tap on the line adds it;
  /// a long press shows its batches.
  Widget _compact(bool out) {
    final stock = out ? (hit.kit != null ? 'None in stock' : 'Out of stock') : hit.kit != null && hit.kit!.canMake == null ? 'Any' : '${hit.stock} in stock';
    return Container(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
      child: Material(
        color: highlighted ? Palette.accentWash : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          onLongPress: onStock,
          child: Padding(
            padding: EdgeInsets.only(left: insteadOf == null ? 10 : 18, right: 10),
            child: Row(children: [
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${hit.kit != null ? 'KIT · ' : ''}${hit.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: out ? Palette.quiet : Palette.ink)),
                  const SizedBox(height: 3),
                  Text(
                      insteadOf != null
                          ? 'In stock instead of $insteadOf'
                          : out
                              ? stock
                              : '$stock · ${soon ? 'expires soon, ' : ''}${expiryLabel(hit.nextExpiry)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, color: insteadOf != null ? Palette.good : out || soon ? Palette.warn : Palette.quiet)),
                ]),
              ),
              const SizedBox(width: 8),
              Text(shillings(price), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _EmptyResults extends StatelessWidget {
  const _EmptyResults({required this.typed, required this.onAsked});
  final String typed;
  final VoidCallback onAsked;
  @override
  Widget build(BuildContext context) {
    final t = typed.trim();
    final message = t.isEmpty
        ? 'Type a medicine name or scan a barcode'
        : RegExp(r'^\d{1,4}$').hasMatch(t)
            ? 'Enter sets the quantity of the last item to $t'
            : 'Nothing matches "$t"';
    final canNote = t.length > 2 && !RegExp(r'^\d+$').hasMatch(t);
    // A small phone may leave the list little height: the words scroll rather than spill.
    return Center(
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(message, textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: Palette.quiet)),
        if (canNote) ...[
          const SizedBox(height: 8),
          TextButton(onPressed: onAsked, child: const Text('Customer asked for it? Note it')),
        ],
      ])),
    );
  }
}
