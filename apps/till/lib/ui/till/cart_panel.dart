import 'package:flutter/material.dart';
import '../../core/device.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../core/clinical.dart';
import '../../core/money.dart';
import '../../data/catalog.dart';
import '../../state/cart.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/table.dart' show ShillingsFormatter;
import '../widgets/dimmable.dart';
import '../widgets/tour.dart';

/// The right side of the till: the sale as it builds up, its totals and Pay.
/// What the till shows about loyalty for this sale.
class LoyaltyInfo {
  const LoyaltyInfo({required this.member, required this.points, required this.earns, required this.canUse, required this.useWorth,
      required this.vouchers});
  final bool member; // a registered client, with loyalty on
  final int points; // their balance now
  final int earns; // what this sale earns them
  final int canUse; // the most points they can spend on it (0: none)
  final int useWorth; // what those points take off
  final bool vouchers; // any voucher could be used, so the Voucher button shows
}

class CartPanel extends StatelessWidget {
  const CartPanel({
    super.key,
    required this.cart,
    required this.number,
    required this.onPay,
    required this.onCustomer,
    required this.onSelect,
    required this.onQty,
    this.onPack,
    this.onInsurance,
    this.onSwap,
    this.onTold,
    this.safety,
    this.loyalty,
    this.onUsePoints,
    this.onRemovePoints,
    this.onVoucher,
    this.onRemoveVoucher,
    this.onDirections,
    this.onDrugInfo,
    this.onPrice,
    this.cheaper,
    this.onCheaper,
    this.expiries,
    this.dim = false,
  });

  /// For each line, the expiry of the batch it sells from (first to expire first); null where none is known.
  final List<LineExpiry?>? expiries;

  /// A price typed on a line: null when taken, else why not (above the list price, over the person's limit).
  final String? Function(int index, int price)? onPrice;

  /// On the chosen line: the same medicine for less, in stock, and how much the client saves.
  final ({String name, int saving})? cheaper;
  final VoidCallback? onCheaper;

  /// Night till: all but the total and Pay is dimmed.
  final bool dim;

  final ValueChanged<int>? onDirections; // write how line i is to be taken
  final ValueChanged<int>? onDrugInfo; // null: drug information switched off
  final LoyaltyInfo? loyalty;
  final VoidCallback? onUsePoints;
  final VoidCallback? onRemovePoints;
  final VoidCallback? onVoucher;
  final VoidCallback? onRemoveVoucher;

  final SafetyResult? safety; // the live safety check of this sale

  final void Function(int index, int part)? onSwap; // swap one medicine of a kit, for this sale
  final void Function(int index, bool told)? onTold; // tick that the client was given a kit's warning
  final VoidCallback? onInsurance; // null: no insurer schemes set up, so insurance is not offered

  final void Function(int index, Pack? pack)? onPack;
  final Cart cart;
  final String number;
  final VoidCallback onPay;
  final VoidCallback? onCustomer; // null: client details are off (Settings), walk-in sales only
  final ValueChanged<int> onSelect;
  final void Function(int index, int qty) onQty;

  @override
  Widget build(BuildContext context) {
    final f = cart.figures;
    final vat = f.vat;
    // On a short screen (a 768-high laptop) the figures and the pay button close up, and a discount of 0 is left out,
    // so the medicines keep room. Alt+D still adds a discount.
    return LayoutBuilder(builder: (context, box) {
    final compact = box.maxHeight < 640;
    final discount = f.discount - cart.rewards;
    return Panel(
      padding: EdgeInsets.fromLTRB(26, compact ? 14 : 18, 26, compact ? 14 : 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Dimmable(
            dim: dim,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(number == 'Practice' ? 'Practice sale' : 'Sale $number', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600))),
          OutlinedButton(
            onPressed: onCustomer,
            style: OutlinedButton.styleFrom(
              shape: const StadiumBorder(),
              side: BorderSide(color: Palette.line),
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            ),
            child: Text(onCustomer == null ? 'Walk-in' : '${cart.customer?.name ?? 'Walk-in'} · Alt+C',
                style: TextStyle(fontSize: 15.5, color: Palette.ink, fontWeight: FontWeight.w400)),
          ),
        ]),
        const SizedBox(height: 10),
        const Divider(),
        if (safety != null && cart.isNotEmpty) SafetyPill(result: safety!),
        Expanded(
          child: cart.isEmpty
              ? Center(
                  child: Text('Items you add appear here', style: TextStyle(fontSize: 16, color: Palette.quiet)),
                )
              : ListView.builder(
                  itemCount: cart.lines.length,
                  itemBuilder: (_, i) => _KeepInView(
                    key: ValueKey('${cart.lines[i].productId}/${cart.lines[i].packSize}'),
                    active: cart.lastAdded == i,
                    child: _LineRow(
                      line: cart.lines[i],
                      figures: f.lines[i],
                      price: cart.lines[i].price(cart.priceList),
                      selected: cart.lastAdded == i,
                      onTap: () => onSelect(i),
                      onQty: (q) => onQty(i, q),
                      onPack: onPack == null ? null : (k) => onPack!(i, k),
                      onSwap: onSwap == null ? null : (part) => onSwap!(i, part),
                      onTold: onTold == null ? null : (v) => onTold!(i, v),
                      onDirections: onDirections == null ? null : () => onDirections!(i),
                      onDrugInfo: onDrugInfo == null ? null : () => onDrugInfo!(i),
                      onPrice: onPrice == null ? null : (v) => onPrice!(i, v),
                      cheaper: cart.lastAdded == i ? cheaper : null,
                      onCheaper: onCheaper,
                      expiry: expiries != null && i < expiries!.length ? expiries![i] : null,
                    ),
                  ),
                ),
        ),
        const Divider(),
        SizedBox(height: compact ? 4 : 10),
        _TotalRow('Subtotal', shillings(f.subtotal), compact: compact),
        if (loyalty != null && cart.isNotEmpty) _LoyaltyStrip(info: loyalty!, cart: cart, onUse: onUsePoints, onVoucher: onVoucher),
        if (!compact || discount != 0) _TotalRow('Discount', discount == 0 ? '0' : shillings(-discount), compact: compact),
        if (cart.voucher != null)
          _RewardRow('Voucher ${cart.voucher!.code}', cart.voucherOff, onRemoveVoucher),
        if (cart.pointsSpent > 0) _RewardRow('Loyalty points (${cart.pointsSpent})', cart.pointsOff, onRemovePoints),
        _TotalRow('VAT', vat == 0 ? 'Exempt' : '${shillings(vat)} included', compact: compact),
        if (onInsurance != null)
          InkWell(
            onTap: onInsurance,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: compact ? 2 : 3),
              child: Row(children: [
                Text('Insurance', style: TextStyle(fontSize: 16, color: Palette.quiet)),
                const SizedBox(width: 12),
                // All the room left goes to the insurer and scheme (a Spacer beside it would take half).
                Expanded(
                  child: Text(
                    cart.insurance == null ? 'Not insured · Alt+I' : '${cart.insurance!.insurerName} · ${cart.insurance!.schemeName} · Alt+I',
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 16, color: cart.insurance == null ? Palette.quiet : Palette.accent),
                  ),
                ),
              ]),
            ),
          ),
        if (cart.insurance != null) ...[
          _TotalRow('Sale total', shillings(f.total), compact: compact),
          _TotalRow('${cart.insurance!.insurerName} pays', shillings(-cart.insurerShare), compact: compact),
        ],
            ]),
          ),
        ),
        SizedBox(height: compact ? 8 : 14),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(cart.insurance == null ? 'Total' : 'Client pays', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
          const Spacer(),
          AnimatedSwitcher(
            duration: Motion.fast,
            transitionBuilder: (c, a) => FadeTransition(opacity: a, child: c),
            child: Text('UGX ${shillings(cart.clientDue)}',
                key: ValueKey(cart.clientDue),
                style: TextStyle(fontSize: compact ? 32 : 38, fontWeight: FontWeight.w700, letterSpacing: -0.5, height: 1.1)),
          ),
        ]),
        SizedBox(height: compact ? 10 : 16),
        TourTarget(id: 'pay', child: TillButton(label: keyless('Charge (F9)'), primary: true, height: compact ? 54 : 64, fontSize: compact ? 20 : 22, onPressed: cart.isEmpty ? null : onPay)),
      ]),
    );
    });
  }
}

/// Scrolls the chosen line fully into view, so the line you just added or picked, with its buttons, is never cut off.
class _KeepInView extends StatefulWidget {
  const _KeepInView({super.key, required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  State<_KeepInView> createState() => _KeepInViewState();
}

class _KeepInViewState extends State<_KeepInView> {
  @override
  void initState() {
    super.initState();
    if (widget.active) _show();
  }

  @override
  void didUpdateWidget(_KeepInView old) {
    super.didUpdateWidget(old);
    if (widget.active) _show();
  }

  void _show() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final position = Scrollable.maybeOf(context)?.position;
        final box = context.findRenderObject();
        if (position == null || box == null) return;
        final viewport = RenderAbstractViewport.maybeOf(box);
        if (viewport == null) return;
        final top = viewport.getOffsetToReveal(box, 0).offset; // line at the top edge
        final bottom = viewport.getOffsetToReveal(box, 1).offset; // line at the bottom edge
        final target = position.pixels > top ? top : (position.pixels < bottom ? bottom : null);
        if (target == null) return;
        position.animateTo(target.clamp(position.minScrollExtent, position.maxScrollExtent),
            duration: Motion.fast, curve: Curves.easeOut);
      });

  @override
  Widget build(BuildContext context) => widget.child;
}

class _RewardRow extends StatelessWidget {
  const _RewardRow(this.label, this.amount, this.onRemove);
  final String label;
  final int amount;
  final VoidCallback? onRemove;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, color: Palette.accent))),
          if (onRemove != null)
            IconButton(
              onPressed: onRemove,
              tooltip: 'Take it off this sale',
              icon: const Icon(Icons.close, size: 18),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 30),
              padding: EdgeInsets.zero,
            ),
          const SizedBox(width: 6),
          Text(shillings(-amount), style: TextStyle(fontSize: 16, color: Palette.accent)),
        ]),
      );
}

/// "320 points · earns 12", with buttons to spend points and to take a voucher.
class _LoyaltyStrip extends StatelessWidget {
  const _LoyaltyStrip({required this.info, required this.cart, this.onUse, this.onVoucher});
  final LoyaltyInfo info;
  final Cart cart;
  final VoidCallback? onUse;
  final VoidCallback? onVoucher;

  @override
  Widget build(BuildContext context) {
    final small = OutlinedButton.styleFrom(
      shape: const StadiumBorder(),
      side: BorderSide(color: Palette.line),
      minimumSize: const Size(0, 34),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      textStyle: const TextStyle(fontSize: 14, fontFamily: 'Inter'),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        Icon(Icons.loyalty_outlined, size: 18, color: info.member ? Palette.accent : Palette.quiet),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            info.member ? '${shillings(info.points)} points · earns ${shillings(info.earns)}' : 'Walk-in: no points',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 15, color: Palette.quiet),
          ),
        ),
        if (info.canUse > 0 && cart.pointsUsed == 0) ...[
          Tooltip(
            message: 'Use ${shillings(info.canUse)} points: UGX ${shillings(info.useWorth)} off',
            child: OutlinedButton(onPressed: onUse, style: small, child: const Text('Use points')),
          ),
          const SizedBox(width: 6),
        ],
        if (info.vouchers && cart.voucher == null) OutlinedButton(onPressed: onVoucher, style: small, child: const Text('Voucher')),
      ]),
    );
  }
}

class _TotalRow extends StatelessWidget {
  const _TotalRow(this.label, this.value, {this.compact = false});
  final String label;
  final String value;
  final bool compact;
  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 2 : 4),
        child: Row(children: [
          Text(label, style: TextStyle(fontSize: 16, color: Palette.quiet)),
          const Spacer(),
          Text(value, style: const TextStyle(fontSize: 16)),
        ]),
      );
}

class _LineRow extends StatelessWidget {
  const _LineRow({
    required this.line,
    required this.figures,
    required this.price,
    required this.selected,
    required this.onTap,
    required this.onQty,
    this.onPack,
    this.onSwap,
    this.onTold,
    this.onDirections,
    this.onDrugInfo,
    this.onPrice,
    this.cheaper,
    this.onCheaper,
    this.expiry,
  });

  final LineExpiry? expiry;
  final String? Function(int price)? onPrice;
  final ({String name, int saving})? cheaper;
  final VoidCallback? onCheaper;
  final VoidCallback? onDirections;
  final VoidCallback? onDrugInfo;
  final ValueChanged<Pack?>? onPack;
  final ValueChanged<int>? onSwap;
  final ValueChanged<bool>? onTold;
  final CartLine line;
  final LineFigures figures;
  final int price;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<int> onQty;

  String get _unitWord => line.qty == 1 ? line.unit.toLowerCase() : _plural(line.unit.toLowerCase());

  static String _plural(String u) {
    if (u.endsWith('ch') || u.endsWith('sh') || u.endsWith('x') || u.endsWith('s')) return '${u}es';
    return '${u}s';
  }

  Widget _expiryTag(LineExpiry e) => Tooltip(
        message: e.full,
        child: Semantics(
          label: e.full,
          child: ExcludeSemantics(
            child: Text(e.short,
                style: TextStyle(fontSize: 14, fontWeight: e.warn ? FontWeight.w600 : FontWeight.w400,
                    color: e.urgent ? Palette.bad : e.warn ? Palette.amber : Palette.quiet)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final detail = [
      '${line.qty} $_unitWord × ${shillings(price)}',
      if (line.byPack) '${line.units} ${line.units == 1 ? line.baseUnit : _plural(line.baseUnit)}',
      if (line.pctOff > 0) '${line.pctOff}% off',
      if (line.priceOverride != null) 'price changed',
    ].join(' · ');
    final packs = onPack != null && line.kit == null && line.choices.length > 1;
    return TweenAnimationBuilder<double>(
      // a new line slides in and fades up, quickly
      tween: Tween(begin: 0, end: 1),
      duration: Motion.normal,
      curve: Motion.curve,
      builder: (_, t, child) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, (1 - t) * 6), child: child)),
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              AnimatedContainer(
                duration: Motion.fast,
                width: 4,
                margin: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: selected ? Palette.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(
                        child: Text(line.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                      ),
                      // an open line needs its second row for editing, so its expiry moves up here
                      if (expiry case final e? when selected) ...[_expiryTag(e), const SizedBox(width: 10)],
                      Text(shillings(figures.total), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                    ]),
                    const SizedBox(height: 3),
                    Row(children: [
                      Expanded(
                        child: selected && line.kit == null
                            ? _InPlace(
                                key: ValueKey('edit ${line.productId}/${line.packSize}'),
                                line: line,
                                price: price,
                                detail: detail,
                                onQty: onQty,
                                onPrice: onPrice,
                                onDone: onTap,
                              )
                            : Text(detail, style: TextStyle(fontSize: 15, color: Palette.quiet)),
                      ),
                      if (expiry case final e? when !selected) ...[_expiryTag(e), const SizedBox(width: 8)],
                      // Pack or units, on every line that can be sold both ways.
                      if (packs) ...[
                        line.choices.length == 2 ? _PackSwitch(line: line, onPack: onPack!) : _PackChooser(line: line, onPack: onPack!),
                        const SizedBox(width: 6),
                      ],
                      if (selected) ...[
                        _QtyButton(icon: Icons.remove, tip: 'One less (−)', onTap: () => onQty(line.qty - 1)),
                        const SizedBox(width: 6),
                        _QtyButton(icon: Icons.add, tip: 'One more (+)', onTap: () => onQty(line.qty + 1)),
                        const SizedBox(width: 6),
                        _QtyButton(icon: Icons.close, tip: 'Remove (Delete)', onTap: () => onQty(0)),
                      ],
                    ]),
                    if (cheaper case final ch? when onCheaper != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: _LineAction(
                          icon: Icons.savings_outlined,
                          label: 'Cheaper: ${ch.name}, ${shillings(ch.saving)} less',
                          done: true,
                          onTap: onCheaper!,
                        ),
                      ),
                    if (line.kit case final kit?) _KitDetail(kit: kit, told: line.told, onSwap: onSwap, onTold: onTold),
                    if (line.kit == null && line.directions != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(line.directions!.lines.map((x) => x.endsWith('.') ? x.substring(0, x.length - 1) : x).join(' · '),
                            maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: Palette.good)),
                      ),
                    if (line.kit == null && selected && (onDirections != null || onDrugInfo != null))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(spacing: 6, children: [
                          if (onDirections != null)
                            _LineAction(
                              icon: line.directions == null ? Icons.edit_note : Icons.check,
                              label: line.directions == null ? 'Directions / label' : 'Directions',
                              done: line.directions != null,
                              onTap: onDirections!,
                            ),
                          if (onDrugInfo != null) _LineAction(icon: Icons.menu_book_outlined, label: 'Drug info', onTap: onDrugInfo!),
                        ]),
                      ),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The chosen line's "2 strips × 1,000", which a click turns into two boxes: how many, and the price. Enter keeps
/// both; Esc puts them back. A lower price becomes a discount, within the person's own limit.
class _InPlace extends StatefulWidget {
  const _InPlace({super.key, required this.line, required this.price, required this.detail, required this.onQty, required this.onDone, this.onPrice});

  /// Hands the keys back to the till's search box.
  final VoidCallback onDone;
  final CartLine line;
  final int price;
  final String detail;
  final ValueChanged<int> onQty;
  final String? Function(int price)? onPrice;
  @override
  State<_InPlace> createState() => _InPlaceState();
}

class _InPlaceState extends State<_InPlace> {
  bool _editing = false;
  String? _problem;
  final _qty = TextEditingController();
  final _price = TextEditingController();
  final _qtyFocus = FocusNode(debugLabel: 'line qty');

  int get _shownPrice => widget.price * (100 - widget.line.pctOff) ~/ 100;

  void _open() {
    _qty.text = '${widget.line.qty}';
    _price.text = shillings(_shownPrice);
    setState(() {
      _editing = true;
      _problem = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _qtyFocus.requestFocus();
      _qty.selection = TextSelection(baseOffset: 0, extentOffset: _qty.text.length);
    });
  }

  void _undo() {
    setState(() {
      _editing = false;
      _problem = null;
    });
    _handBack();
  }

  /// After the boxes have gone, so the focus they held does not fall back to the page.
  void _handBack() => WidgetsBinding.instance.addPostFrameCallback((_) => widget.onDone());

  void _keep() {
    final q = int.tryParse(_qty.text.trim());
    final p = parseShillings(_price.text);
    if (q == null || q < 0) return setState(() => _problem = 'Type how many, such as 2');
    if (p == null) return setState(() => _problem = 'Type the price, such as 1,000');
    // How many first, then the price, so the price is taken on the line as it now is.
    if (q != widget.line.qty) widget.onQty(q);
    if (q == 0) return;
    if (p != _shownPrice && widget.onPrice != null) {
      final no = widget.onPrice!(p);
      if (no != null) return setState(() => _problem = no);
    }
    setState(() => _editing = false);
    _handBack();
  }

  @override
  void dispose() {
    _qty.dispose();
    _price.dispose();
    _qtyFocus.dispose();
    super.dispose();
  }

  InputDecoration _box(String? suffix) => InputDecoration(
        isDense: true,
        suffixText: suffix,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
      );

  @override
  Widget build(BuildContext context) {
    if (!_editing) {
      return Tooltip(
        message: 'Click to change how many or the price',
        waitDuration: const Duration(milliseconds: 500),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: _open,
          child: Row(children: [
            Flexible(child: Text(widget.detail, style: TextStyle(fontSize: 15, color: Palette.quiet, decoration: TextDecoration.underline, decorationStyle: TextDecorationStyle.dotted, decorationColor: Palette.faint))),
            const SizedBox(width: 4),
            Icon(Icons.edit_outlined, size: 14, color: Palette.faint),
          ]),
        ),
      );
    }
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
          _undo();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          SizedBox(
            width: 64,
            child: TextField(
              key: const ValueKey('line qty'),
              controller: _qty,
              focusNode: _qtyFocus,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: const TextStyle(fontSize: 15),
              decoration: _box(null),
              onEditingComplete: () {}, // Enter keeps the focus here, so a refused price can be put right or Esc'd
              onSubmitted: (_) => _keep(),
            ),
          ),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text('×', style: TextStyle(fontSize: 15, color: Palette.quiet))),
          SizedBox(
            width: 110,
            child: TextField(
              key: const ValueKey('line price'),
              controller: _price,
              enabled: widget.onPrice != null,
              keyboardType: TextInputType.number,
              inputFormatters: [const ShillingsFormatter()],
              style: const TextStyle(fontSize: 15),
              decoration: _box(null),
              onEditingComplete: () {}, // Enter keeps the focus here, so a refused price can be put right or Esc'd
              onSubmitted: (_) => _keep(),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(tooltip: keyless('Keep (Enter)'), visualDensity: VisualDensity.compact, icon: Icon(Icons.check, size: 18, color: Palette.good), onPressed: _keep),
          IconButton(tooltip: keyless('Put back (Esc)'), visualDensity: VisualDensity.compact, icon: Icon(Icons.undo, size: 18, color: Palette.quiet), onPressed: _undo),
        ]),
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(_problem!, style: TextStyle(fontSize: 13.5, color: Palette.warn)),
          ),
      ]),
    );
  }
}

/// Pack or units, for a medicine sold both ways: two small buttons, the one in use filled.
class _PackSwitch extends StatelessWidget {
  const _PackSwitch({required this.line, required this.onPack});
  final CartLine line;
  final ValueChanged<Pack?> onPack;
  @override
  Widget build(BuildContext context) {
    String label(Pack? k) => k == null ? upFirst(line.baseUnit) : upFirst(k.name);
    Widget side(Pack? k, {required bool first}) {
      final on = (k?.size ?? 1) == line.packSize;
      return Semantics(
        button: true,
        selected: on,
        label: 'Sell by the ${label(k).toLowerCase()}',
        child: InkWell(
          onTap: on ? null : () => onPack(k),
          borderRadius: BorderRadius.horizontal(left: Radius.circular(first ? 6 : 0), right: Radius.circular(first ? 0 : 6)),
          child: Container(
            height: 26,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? Palette.accentWash : null,
              borderRadius: BorderRadius.horizontal(left: Radius.circular(first ? 6 : 0), right: Radius.circular(first ? 0 : 6)),
            ),
            child: Text(label(k), style: TextStyle(fontSize: 13.5, color: on ? Palette.ink : Palette.quiet, fontWeight: on ? FontWeight.w600 : null)),
          ),
        ),
      );
    }

    final c = line.choices;
    return Tooltip(
      message: 'Sell by the pack or one at a time (/)',
      waitDuration: const Duration(milliseconds: 600),
      child: Container(
        decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(7)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          side(c[0], first: true),
          Container(width: 1, height: 26, color: Palette.line),
          side(c[1], first: false),
        ]),
      ),
    );
  }
}

class _LineAction extends StatelessWidget {
  const _LineAction({required this.icon, required this.label, required this.onTap, this.done = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool done;
  @override
  Widget build(BuildContext context) {
    final colour = done ? Palette.good : Palette.quiet;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: AnimatedContainer(
        duration: Motion.fast,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: done ? Palette.good.withValues(alpha: 0.08) : null,
          border: Border.all(color: done ? Palette.good.withValues(alpha: 0.5) : Palette.line),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: colour),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(fontSize: 13, color: colour, fontWeight: FontWeight.w500)),
        ]),
      ),
    );
  }
}

class _QtyButton extends StatelessWidget {
  const _QtyButton({required this.icon, required this.tip, required this.onTap});
  final IconData icon;
  final String tip;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Tooltip(
        message: tip,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Container(
            width: 30,
            height: 26,
            decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(6)),
            child: Icon(icon, size: 16, color: Palette.quiet),
          ),
        ),
      );
}

/// Sells the line by the strip, box or single unit: the medicine's own packs (also the / key on the till).
class _PackChooser extends StatelessWidget {
  const _PackChooser({required this.line, required this.onPack});
  final CartLine line;
  final ValueChanged<Pack?> onPack;

  String _label(Pack? k) => k == null ? upFirst(line.baseUnit) : '${k.name} of ${k.size}';

  @override
  Widget build(BuildContext context) {
    Pack? current;
    for (final k in line.packs) {
      if (k.size == line.packSize) current = k;
    }
    return Tooltip(
      message: 'Sell by the pack or one at a time (/)',
      child: PopupMenuButton<int>(
        tooltip: '',
        onSelected: (size) {
          Pack? pick;
          for (final k in line.packs) {
            if (k.size == size) pick = k;
          }
          onPack(pick);
        },
        itemBuilder: (_) => [
          for (final k in line.choices)
            PopupMenuItem(value: k?.size ?? 1, child: Text(_label(k), style: const TextStyle(fontSize: 15))),
        ],
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(6)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(_label(current), style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
            Icon(Icons.arrow_drop_down, size: 18, color: Palette.quiet),
          ]),
        ),
      ),
    );
  }
}


/// Under a kit line: what goes in it (with Swap for each medicine), its services and the warning to give.
class _KitDetail extends StatelessWidget {
  const _KitDetail({required this.kit, required this.told, this.onSwap, this.onTold});
  final KitInfo kit;
  final bool told;
  final ValueChanged<int>? onSwap;
  final ValueChanged<bool>? onTold;

  @override
  Widget build(BuildContext context) {
    final small = TextStyle(fontSize: 14, color: Palette.quiet);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(kit.canMake == null ? 'Can make any' : 'Can make ${kit.canMake}', style: small),
        for (var p = 0; p < kit.parts.length; p++)
          if (!kit.parts[p].isService)
            Row(children: [
              Expanded(
                child: Text(
                  '${kit.parts[p].qty} × ${kit.parts[p].name}${kit.parts[p].swappedFrom.isEmpty ? '' : ' (for ${kit.parts[p].swappedFrom})'}',
                  style: small.copyWith(color: kit.parts[p].swappedFrom.isEmpty ? Palette.quiet : Palette.accent),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (onSwap != null)
                TextButton(
                  onPressed: () => onSwap!(p),
                  style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size(0, 28)),
                  child: const Text('Swap', style: TextStyle(fontSize: 14)),
                ),
            ]),
        if (kit.services.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(spacing: 6, runSpacing: 4, children: [
              for (final sv in kit.services)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: Palette.rail, borderRadius: BorderRadius.circular(10)),
                  child: Text(sv.name, style: const TextStyle(fontSize: 13)),
                ),
            ]),
          ),
        if (kit.warning.trim().isNotEmpty)
          kit.ack
              ? InkWell(
                  onTap: onTold == null ? null : () => onTold!(!told),
                  child: Row(children: [
                    Checkbox(value: told, onChanged: onTold == null ? null : (v) => onTold!(v ?? false), visualDensity: VisualDensity.compact),
                    Expanded(child: Text('I told the client: ${kit.warning.trim()}', style: TextStyle(fontSize: 14, color: Palette.amber))),
                  ]),
                )
              : Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.info_outline, size: 16, color: Palette.amber),
                    const SizedBox(width: 6),
                    Expanded(child: Text(kit.warning.trim(), style: TextStyle(fontSize: 14, color: Palette.amber))),
                  ]),
                ),
      ]),
    );
  }
}


/// The safety check above the lines: a quiet "Safety checked" when nothing was found, or the findings, worst first.
class SafetyPill extends StatefulWidget {
  const SafetyPill({super.key, required this.result});
  final SafetyResult result;

  @override
  State<SafetyPill> createState() => _SafetyPillState();
}

class _SafetyPillState extends State<SafetyPill> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    if (r.findings.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: Row(children: [
          Icon(r.allergiesKnown ? Icons.verified_user_outlined : Icons.help_outline, size: 17, color: r.allergiesKnown ? Palette.good : Palette.quiet),
          const SizedBox(width: 6),
          Text(r.allergiesKnown ? 'Safety checked' : 'Allergies unknown · interactions checked',
              style: TextStyle(fontSize: 13.5, color: r.allergiesKnown ? Palette.good : Palette.quiet)),
        ]),
      );
    }
    final colour = r.major ? Palette.bad : Palette.amber;
    final n = r.findings.length;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Material(
        color: r.major ? Palette.badSoft : Palette.amberSoft,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => setState(() => open = !open),
          child: AnimatedSize(
            duration: Motion.normal,
            curve: Motion.curve,
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Icon(r.major ? Icons.report_outlined : Icons.warning_amber_rounded, size: 19, color: colour),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('$n safety check${n == 1 ? '' : 's'}: ${r.findings.first.text}',
                        maxLines: open ? 4 : 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, color: colour, fontWeight: FontWeight.w600)),
                  ),
                  Icon(open ? Icons.expand_less : Icons.expand_more, size: 20, color: colour),
                ]),
                if (open)
                  for (final f in r.findings.skip(1))
                    Padding(
                      padding: const EdgeInsets.only(top: 6, left: 27),
                      child: Text('${f.level == SafetyLevel.major ? 'Major' : 'Caution'} · ${f.kind}: ${f.text}',
                          style: TextStyle(fontSize: 13.5, color: f.level == SafetyLevel.major ? Palette.bad : Palette.amber)),
                    ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The expiry a till line sells from, said short ("Exp 08/27", "Exp 08/27 +1" when it spans batches) and in full.
class LineExpiry {
  const LineExpiry(this.short, this.full, {this.warn = false, this.urgent = false});
  final String short;
  final String full;
  final bool warn; // within the expiry warning
  final bool urgent; // within a month
}
