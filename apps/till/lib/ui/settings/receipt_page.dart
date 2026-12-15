import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/directions.dart';
import '../../core/money.dart';
import '../../data/database.dart';
import '../../data/dashboard.dart' show deliveryGapDefault;
import '../../data/vat.dart';
import '../../data/reorder_levels.dart';
import '../../sync/rxpos_accounts.dart' show rxposLinked;
import '../../print/a4.dart';
import '../../print/logo.dart';
import '../../print/receipt.dart';
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/forms.dart';
import '../widgets/page_frame.dart';
import '../widgets/receipt_paper.dart';

/// Settings > Receipts & payments: what the receipt says, with a live preview, and which payments the till takes.
class ReceiptSettingsPage extends ConsumerStatefulWidget {
  const ReceiptSettingsPage({super.key});
  @override
  ConsumerState<ReceiptSettingsPage> createState() => _ReceiptSettingsPageState();
}

class _ReceiptSettingsPageState extends ConsumerState<ReceiptSettingsPage> {
  late ReceiptStyle style = readReceiptStyle(ref.read(databaseProvider), width: ref.read(printerSetupProvider).width);
  late final address = TextEditingController(text: style.address);
  late final phone = TextEditingController(text: style.phone);
  late final tin = TextEditingController(text: style.tin);
  late final footer = TextEditingController(text: style.footer);
  late final hours = TextEditingController(text: (ref.read(databaseProvider).setting('display.hours') as String?) ?? '');
  late final A4Style a4 = readA4Style(ref.read(databaseProvider));
  late final bank = TextEditingController(text: a4.bank);
  late final momo = TextEditingController(text: a4.momo);
  late final terms = TextEditingController(text: a4.terms);
  late bool showCashier = style.showCashier;
  late bool qr = style.qr;
  late bool batches = style.batches;
  late ReceiptLogo? logo = style.logo;
  late List<(TextEditingController, PayMethod)> payRows = _payRowsOf(ref.read(settingsProvider).payOptions);
  late bool sellExpired = ref.read(settingsProvider).allowExpiredSales;
  late bool sellBelowZero = ref.read(settingsProvider).allowNegativeStock;
  late String clientCapture = ref.read(settingsProvider).clientCapture;
  late bool shopWindow = ref.read(databaseProvider).setting('display.shop_window') == true;
  late final warnDays = TextEditingController(text: '${ref.read(settingsProvider).expiryWarnDays}');
  late final lossLimit = TextEditingController(text: '${ref.read(settingsProvider).stockLossLimit}');
  late final refundAbove = TextEditingController(text: '${ref.read(settingsProvider).refundApproveAbove}');
  late final retailMarkup = TextEditingController(text: '${ref.read(settingsProvider).retailMarkupPct}');
  late final wholesaleMarkup = TextEditingController(text: '${ref.read(settingsProvider).wholesaleMarkupPct}');
  late final roundTo = TextEditingController(text: '${ref.read(settingsProvider).priceRoundTo}');
  late final targetMargin = TextEditingController(text: '${ref.read(settingsProvider).targetMarginPct}');
  late final leadDays = TextEditingController(text: '${ref.read(settingsProvider).orderLeadDays}');
  late final coverDays = TextEditingController(text: '${ref.read(settingsProvider).orderCoverDays}');
  late int windowDays = ref.read(settingsProvider).orderWindowDays;
  late bool wholePacks = ref.read(settingsProvider).orderWholePacks;
  late bool retailPacks = ref.read(settingsProvider).retailInPacks;
  late bool wholesalePacks = ref.read(settingsProvider).wholesaleInPacks;
  late final LevelRule _levels = LevelRule.read(ref.read(databaseProvider));
  late bool autoLevels = _levels.on;
  late final levelDays = TextEditingController(text: '${_levels.days}');
  late final safetyDays = TextEditingController(text: '${_levels.safety}');
  late final dailyLoss = TextEditingController(text: '${ref.read(settingsProvider).dailyLossLimit}');
  late int orderDay = ref.read(settingsProvider).orderDay;
  late final deliveryGap = TextEditingController(
      text: '${switch (ref.read(databaseProvider).setting('stock.delivery_gap_days')) { final int v when v >= 0 => v, _ => deliveryGapDefault }}');
  late final commission = TextEditingController(text: _pctText(ref.read(settingsProvider).commissionPct));
  static String _pctText(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';
  late final Vat _vat = Vat(ref.read(databaseProvider));
  late final bool vatFromRxpos = rxposLinked(ref.read(databaseProvider));
  late final vatRate = TextEditingController(text: Vat.pct(_vat.standardBp).replaceAll('%', ''));
  late TaxCategory vatDefault = _vat.unclassified;
  final _unsaved = <String>{}; // the sections with changes not saved yet
  bool get dirty => _unsaved.isNotEmpty;

  @override
  void dispose() {
    for (final c in [address, phone, tin, footer, hours, bank, momo, terms, warnDays, lossLimit, refundAbove, retailMarkup, wholesaleMarkup,
      roundTo, targetMargin, leadDays, coverDays, dailyLoss, vatRate, commission, deliveryGap, levelDays, safetyDays]) {
      c.dispose();
    }
    for (final (c, _) in payRows) {
      c.dispose();
    }
    super.dispose();
  }

  ReceiptStyle get _style => ReceiptStyle(
        width: style.width,
        address: address.text.trim(),
        phone: phone.text.trim(),
        tin: tin.text.trim(),
        footer: footer.text.trim(),
        showCashier: showCashier,
        qr: qr,
        batches: batches,
        logo: logo,
      );

  Future<void> _pickLogo() async {
    final picked = await ref.read(logoFileProvider)();
    if (!mounted) return;
    if (picked == null) {
      notify(context, 'That picture could not be read. Try a PNG or JPEG.', problem: true);
      return;
    }
    setState(() => logo = picked);
    _touch();
  }

  static const _onReceipt = 'On every receipt', _client = 'Client screen', _payments = 'Payments the till takes', _a4 = 'On A4 papers',
      _rules = 'Stock and safety rules', _pricing = 'Prices and ordering', _vatTitle = 'VAT';

  static List<(TextEditingController, PayMethod)> _payRowsOf(List<PayOption> l) =>
      [for (final o in l) (TextEditingController(text: o.label), o.method)];

  void _setPayRows(List<PayOption> l) {
    final gone = payRows;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final (c, _) in gone) {
        c.dispose();
      }
    });
    payRows = _payRowsOf(l);
  }

  void _touch([String section = _onReceipt]) => setState(() => _unsaved.add(section));

  void _resetReceipt() {
    const usual = ReceiptStyle();
    address.text = usual.address;
    phone.text = usual.phone;
    tin.text = usual.tin;
    footer.text = usual.footer;
    showCashier = usual.showCashier;
    qr = usual.qr;
    batches = usual.batches;
    logo = null;
    _touch(_onReceipt);
  }

  void _save() {
    final db = ref.read(databaseProvider);
    final rate = double.tryParse(vatRate.text.trim().replaceAll('%', ''));
    final comm = commission.text.trim().isEmpty ? 0.0 : double.tryParse(commission.text.trim().replaceAll('%', ''));
    if (comm == null || comm < 0 || comm > 100) {
      notify(context, 'Staff commission: type a percent from 0 to 100, or 0 for none', problem: true);
      return;
    }
    if (!vatFromRxpos && (rate == null || rate < 0 || rate > 100)) {
      notify(context, 'VAT standard rate: type a percent from 0 to 100, such as 18', problem: true);
      return;
    }
    db.transaction(() {
      if (!vatFromRxpos && ((rate! * 100).round() != _vat.standardBp || vatDefault != _vat.unclassified)) {
        _vat.set(standardBp: (rate * 100).round(), unclassified: vatDefault);
      }
      saveReceiptStyle(db, _style);
      db.setSetting('display.hours', hours.text.trim());
      db.setSetting('display.shop_window', shopWindow);
      saveA4Extras(db, bank: bank.text.trim(), momo: momo.text.trim(), terms: terms.text.trim().isEmpty ? A4Style.usualTerms : terms.text.trim());
      if (!vatFromRxpos) {
        final options = readPayNames([for (final (c, m) in payRows) {'name': c.text.trim(), 'type': m.code}])!;
        db.setSetting('pay.list', [for (final o in options) o.toJson()]);
        db.setSetting('pay.methods', [for (final m in PayMethod.values) if (options.any((o) => o.method == m)) m.code]);
      }
      db.setSetting('stock.allow_expired', sellExpired);
      db.setSetting('stock.sell_below_zero', sellBelowZero);
      db.setSetting('till.client_capture', clientCapture);
      db.setSetting('till.client_required', clientCapture == 'required');
      db.setSetting('stock.expiry_warn_days', int.tryParse(warnDays.text.trim()) ?? const Settings().expiryWarnDays);
      db.setSetting('stock.loss_limit', int.tryParse(lossLimit.text.trim()) ?? const Settings().stockLossLimit);
      db.setSetting('refund.approve_above', int.tryParse(refundAbove.text.trim()) ?? const Settings().refundApproveAbove);
      const d = Settings();
      db.setSetting('price.retail_markup', int.tryParse(retailMarkup.text.trim()) ?? d.retailMarkupPct);
      db.setSetting('price.wholesale_markup', int.tryParse(wholesaleMarkup.text.trim()) ?? d.wholesaleMarkupPct);
      db.setSetting('price.round_to', int.tryParse(roundTo.text.trim()) ?? d.priceRoundTo);
      db.setSetting('price.target_margin', (int.tryParse(targetMargin.text.trim()) ?? d.targetMarginPct).clamp(0, 95));
      db.setSetting('order.lead_days', int.tryParse(leadDays.text.trim()) ?? d.orderLeadDays);
      db.setSetting('order.cover_days', int.tryParse(coverDays.text.trim()) ?? d.orderCoverDays);
      db.setSetting('order.window_days', windowDays);
      db.setSetting('order.whole_packs', wholePacks);
      db.setSetting('sell.retail', retailPacks ? 'pack' : 'unit');
      db.setSetting('sell.wholesale', wholesalePacks ? 'pack' : 'unit');
      db.setSetting('order.auto_levels', autoLevels);
      db.setSetting('order.level_days', (int.tryParse(levelDays.text.trim()) ?? 0) > 0 ? int.parse(levelDays.text.trim()) : LevelRule.usual.days);
      db.setSetting('order.safety_days', int.tryParse(safetyDays.text.trim()) ?? LevelRule.usual.safety);
      db.setSetting('order.day', orderDay);
      db.setSetting('stock.delivery_gap_days', int.tryParse(deliveryGap.text.trim()) ?? deliveryGapDefault);
      db.setSetting('staff.commission_pct', comm == comm.roundToDouble() ? comm.round() : comm);
      db.setSetting('stock.daily_loss_limit', int.tryParse(dailyLoss.text.trim()) ?? d.dailyLossLimit);
    });
    ref.read(dataVersionProvider.notifier).bump();
    setState(_unsaved.clear);
    notify(context, 'Saved');
  }

  ReceiptData _sample() {
    final s = ref.read(sessionProvider);
    return ReceiptData(
      pharmacy: s.pharmacy,
      branch: s.branch,
      number: '${s.tillCode}-000123',
      at: ref.read(clockProvider)(),
      cashier: s.userName,
      customer: null,
      lines: const [
        ReceiptItem(name: 'Paracetamol 500 mg', unit: 'strip', qty: 2, unitPrice: 1000, discount: 0, total: 2000, batches: 'PC2291 exp 02/28'),
        ReceiptItem(name: 'Amoxicillin 500 mg', unit: 'strip', qty: 1, unitPrice: 3000, discount: 300, total: 2700,
            batches: 'AX0412 exp 11/27', directions: Directions(dose: '1 capsule', often: '3 times a day', days: 5, warnings: ['full_course'])),
      ],
      subtotal: 4700,
      discount: 0,
      vat: 0,
      total: 4700,
      payments: const [ReceiptPayment(PayMethod.cash, 4700, 10000, '')],
      voided: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = _style;
    final preview = layoutReceipt(_sample(), st);
    return PageFrame(
      title: 'Receipts & payments',
      trailing: SizedBox(width: 160, child: TillButton(label: dirty ? 'Save changes' : 'Saved', primary: dirty, onPressed: dirty ? _save : null)),
      child: Panes(labels: const ['Settings', 'Preview'], least: 900, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: ListView(children: [
            FormSection(
              title: _onReceipt,
              note: 'The pharmacy and branch names come from Users & Roles.',
              unsaved: _unsaved.contains(_onReceipt),
              onReset: _resetReceipt,
              children: [
                FormRow(label: 'Address', child: FormText(controller: address, hint: 'Plot 12, Kampala Road', onChanged: (_) => _touch())),
                FormRow(label: 'Phone', child: FormText(controller: phone, hint: '0772 123456', onChanged: (_) => _touch())),
                FormRow(label: 'TIN', help: 'Your URA tax number, if you want it shown', child: FormText(controller: tin, onChanged: (_) => _touch())),
                FormRow(
                  label: 'Message at the bottom',
                  child: FormText(controller: footer, maxLines: 3, onChanged: (_) => _touch()),
                ),
                FormSwitch(
                  label: 'Show who served the customer',
                  value: showCashier,
                  onChanged: (v) {
                    showCashier = v;
                    _touch();
                  },
                ),
                FormSwitch(
                  label: 'Batch number and expiry under each medicine',
                  value: batches,
                  onChanged: (v) {
                    batches = v;
                    _touch();
                  },
                ),
                FormSwitch(
                  label: 'QR code with the sale number at the foot, for returns',
                  value: qr,
                  onChanged: (v) {
                    qr = v;
                    _touch();
                  },
                ),
                FormRow(
                  label: 'Logo',
                  help: 'Printed in black and white at the top. A simple dark logo on white prints best.',
                  child: Wrap(spacing: 0, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    OutlinedButton.icon(
                      onPressed: _pickLogo,
                      icon: const Icon(Icons.image_outlined, size: 18),
                      label: Text(logo == null ? 'Choose a picture' : 'Choose another'),
                    ),
                    if (logo != null) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        style: dangerText(),
                        onPressed: () {
                          setState(() => logo = null);
                          _touch();
                        },
                        child: const Text('No logo'),
                      ),
                    ],
                  ]),
                ),
              ],
            ),
            FormSection(
              title: _client,
              unsaved: _unsaved.contains(_client),
              note: 'When no sale is open, the screen facing the client shows the pharmacy name, the receipt logo, these hours and a health tip.',
              children: [
                FormRow(
                  label: 'Opening hours',
                  child: FormText(controller: hours, hint: 'Mon to Sat 8:00 to 21:00 · Sun 10:00 to 18:00', onChanged: (_) => _touch(_client)),
                ),
                FormSwitch(
                  label: 'Shop window: show medicines in stock, with their prices, between the health tips '
                      '(never prescription-only or controlled medicines)',
                  value: shopWindow,
                  onChanged: (v) {
                    shopWindow = v;
                    _touch(_client);
                  },
                ),
              ],
            ),
            FormSection(
              title: _a4,
              note: 'Invoices, proformas, statements and delivery notes use the logo, address, phone and TIN above, '
                  'and these details. Bank and mobile money show on invoices with a balance, proformas and statements; '
                  'put the bank, account name and number on separate lines. Leave a box empty to keep it off the paper.',
              unsaved: _unsaved.contains(_a4),
              onReset: () {
                bank.clear();
                momo.clear();
                terms.text = A4Style.usualTerms;
                _touch(_a4);
              },
              children: [
                FormRow(
                  label: 'Pay by bank',
                  child: FormText(controller: bank, maxLines: 3, hint: 'Stanbic Bank, Kampala Road\nSample Pharmacy Ltd\n9030012345678',
                      onChanged: (_) => _touch(_a4)),
                ),
                FormRow(
                  label: 'Pay by mobile money',
                  child: FormText(controller: momo, maxLines: 2, hint: 'MTN MoMo merchant code 123456\nSample Pharmacy',
                      onChanged: (_) => _touch(_a4)),
                ),
                FormRow(
                  label: 'Proforma terms',
                  child: FormText(controller: terms, maxLines: 3, onChanged: (_) => _touch(_a4)),
                ),
              ],
            ),
            FormSection(
              title: _payments,
              note: vatFromRxpos
                  ? 'Set for the whole pharmacy (Settings > Payments) and shared by every till: this till is linked and takes its payment methods.'
                  : 'The name shows on the till and the receipt. The type decides how it is treated: Cash asks for the '
                      'amount handed over and gives change; Mobile Money can ask the client\'s phone; Credit goes on the '
                      'client\'s account; Other just records it (card, bank, insurance cheque). Cash is always on.',
              unsaved: _unsaved.contains(_payments),
              onReset: vatFromRxpos
                  ? null
                  : () {
                      _setPayRows(const Settings().payOptions);
                      _touch(_payments);
                    },
              children: [
                for (final (i, (c, m)) in payRows.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Expanded(
                        child: FormText(
                          key: ValueKey('pay-name-$i'),
                          controller: c,
                          enabled: !vatFromRxpos,
                          hint: m.label,
                          onChanged: (_) => _touch(_payments),
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 190,
                        child: DropdownButtonFormField<PayMethod>(
                          key: ValueKey('pay-type-$i-${m.code}'),
                          initialValue: m,
                          isExpanded: true,
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          items: [for (final t in PayMethod.values) DropdownMenuItem(value: t, child: Text(payTypeWords(t)))],
                          onChanged: vatFromRxpos
                              ? null
                              : (t) {
                                  if (t == null) return;
                                  payRows[i] = (c, t);
                                  _touch(_payments);
                                },
                        ),
                      ),
                      IconButton(
                        tooltip: 'Delete',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: vatFromRxpos || payRows.length <= 1
                            ? null
                            : () {
                                final gone = payRows.removeAt(i).$1;
                                WidgetsBinding.instance.addPostFrameCallback((_) => gone.dispose());
                                _touch(_payments);
                              },
                      ),
                    ]),
                  ),
                if (!vatFromRxpos)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.add),
                      label: const Text('Add payment method'),
                      onPressed: () {
                        payRows.add((TextEditingController(), PayMethod.card));
                        _touch(_payments);
                      },
                    ),
                  ),
              ],
            ),
            FormSection(
              title: _rules,
              note: 'Shared by every till. A manager is anyone whose role may approve.',
              unsaved: _unsaved.contains(_rules),
              onReset: () {
                const d = Settings();
                sellExpired = d.allowExpiredSales;
                sellBelowZero = d.allowNegativeStock;
                clientCapture = d.clientCapture;
                warnDays.text = '${d.expiryWarnDays}';
                lossLimit.text = '${d.stockLossLimit}';
                dailyLoss.text = '${d.dailyLossLimit}';
                refundAbove.text = '${d.refundApproveAbove}';
                _touch(_rules);
              },
              children: [
                FormSwitch(
                  label: 'Expired stock may be sold',
                  help: 'Only once the stock in date has run out, and each time the seller must say why',
                  value: sellExpired,
                  onChanged: (v) {
                    sellExpired = v;
                    _touch(_rules);
                  },
                ),
                FormSwitch(
                  label: 'Sell more than the system shows',
                  help: 'The sale goes through and the stock shows below zero until a delivery or count',
                  value: sellBelowZero,
                  onChanged: (v) {
                    sellBelowZero = v;
                    _touch(_rules);
                  },
                ),
                FormRow(
                  label: 'Client details at the till',
                  help: switch (clientCapture) {
                    'off' => 'Off: walk-in sales only; the till does not ask for a client',
                    'required' => 'Required: every sale needs a client; walk-in sales are refused (F3 picks or adds one)',
                    _ => 'Optional: the cashier may add or choose a client (F3)',
                  },
                  controlWidth: 330,
                  child: Choice<String>(
                    key: const Key('client-capture'),
                    options: const [('off', 'Off'), ('optional', 'Optional'), ('required', 'Required')],
                    value: clientCapture,
                    onChanged: (v) {
                      clientCapture = v;
                      _touch(_rules);
                    },
                  ),
                ),
                FormRow(
                  label: 'Warn of expiry, days ahead',
                  controlWidth: 140,
                  child: FormText(controller: warnDays, digitsOnly: true, onChanged: (_) => _touch(_rules)),
                ),
                FormRow(
                  label: 'Stock loss a manager approves, UGX',
                  help: 'One adjustment or count line losing more than this at cost needs a manager\'s PIN. 0: never',
                  controlWidth: 140,
                  child: FormText(controller: lossLimit, digitsOnly: true, onChanged: (_) => _touch(_rules)),
                ),
                FormRow(
                  label: 'Loss watch: a day\'s loss over, UGX',
                  help: 'Stock lost in one day (at cost) over this rings the owner\'s bell. 0: never',
                  controlWidth: 140,
                  child: FormText(controller: dailyLoss, digitsOnly: true, onChanged: (_) => _touch(_rules)),
                ),
                FormRow(
                  label: 'Refund a manager approves, UGX',
                  help: 'Money back above this needs a manager\'s PIN. 0: never',
                  controlWidth: 140,
                  child: FormText(controller: refundAbove, digitsOnly: true, onChanged: (_) => _touch(_rules)),
                ),
              ],
            ),
            FormSection(
              title: _pricing,
              note: 'Used to fill prices from costs on a medicine and a delivery, and by the reorder list.',
              unsaved: _unsaved.contains(_pricing),
              onReset: () {
                const d = Settings();
                retailMarkup.text = '${d.retailMarkupPct}';
                wholesaleMarkup.text = '${d.wholesaleMarkupPct}';
                roundTo.text = '${d.priceRoundTo}';
                targetMargin.text = '${d.targetMarginPct}';
                leadDays.text = '${d.orderLeadDays}';
                coverDays.text = '${d.orderCoverDays}';
                windowDays = d.orderWindowDays;
                wholePacks = d.orderWholePacks;
                retailPacks = d.retailInPacks;
                wholesalePacks = d.wholesaleInPacks;
                autoLevels = LevelRule.usual.on;
                levelDays.text = '${LevelRule.usual.days}';
                safetyDays.text = '${LevelRule.usual.safety}';
                orderDay = d.orderDay;
                commission.text = _pctText(d.commissionPct);
                deliveryGap.text = '$deliveryGapDefault';
                _touch(_pricing);
              },
              children: [
                FormRow(
                  label: 'Retail markup on cost, %',
                  controlWidth: 140,
                  child: FormText(controller: retailMarkup, digitsOnly: true, onChanged: (_) => _touch(_pricing)),
                ),
                FormRow(
                  label: 'Wholesale markup on cost, %',
                  controlWidth: 140,
                  child: FormText(controller: wholesaleMarkup, digitsOnly: true, onChanged: (_) => _touch(_pricing)),
                ),
                FormRow(
                  label: 'Round prices up to, UGX',
                  help: 'For example 100: a cost of 1,234 at 40% becomes 1,800',
                  controlWidth: 140,
                  child: FormText(controller: roundTo, digitsOnly: true, onChanged: (_) => _touch(_pricing)),
                ),
                FormRow(
                  label: 'Margin to keep, %',
                  help: 'A delivery that leaves less than this on the price shows a suggested price',
                  controlWidth: 140,
                  child: FormText(controller: targetMargin, digitsOnly: true, onChanged: (_) => _touch(_pricing)),
                ),
                FormRow(
                  label: 'Deliveries take, days',
                  controlWidth: 140,
                  child: FormText(controller: leadDays, digitsOnly: true, onChanged: (_) => _touch(_pricing)),
                ),
                FormRow(
                  label: 'An order should last, days',
                  controlWidth: 140,
                  child: FormText(controller: coverDays, digitsOnly: true, onChanged: (_) => _touch(_pricing)),
                ),
                FormRow(
                  label: 'Rate of sale from the last',
                  child: Choice<int>(
                    options: const [(30, '30 days'), (60, '60 days'), (90, '90 days')],
                    value: windowDays,
                    onChanged: (v) {
                      setState(() => windowDays = v);
                      _touch(_pricing);
                    },
                  ),
                ),
                FormRow(
                  label: 'Order day',
                  help: 'That day the bell reminds whoever receives stock to look at the reorder list',
                  controlWidth: 200,
                  child: DropdownButton<int>(
                    isExpanded: true,
                    value: orderDay,
                    items: [
                      for (final (v, n) in const [(0, 'None'), (1, 'Monday'), (2, 'Tuesday'), (3, 'Wednesday'), (4, 'Thursday'),
                        (5, 'Friday'), (6, 'Saturday'), (7, 'Sunday')])
                        DropdownMenuItem(value: v, child: Text(n)),
                    ],
                    onChanged: (v) {
                      setState(() => orderDay = v ?? orderDay);
                      _touch(_pricing);
                    },
                  ),
                ),
                FormRow(
                  label: 'Remind when no delivery is recorded for, days',
                  help: 'The dashboard asks whether every delivery was entered. 0 turns it off',
                  controlWidth: 140,
                  child: FormText(controller: deliveryGap, digitsOnly: true, onChanged: (_) => _touch(_pricing)),
                ),
                FormRow(
                  label: 'Staff commission on sales, %',
                  help: 'Shown beside each person in Reports > Sales, By person. 0 for none',
                  controlWidth: 140,
                  child: FormText(controller: commission, onChanged: (_) => _touch(_pricing)),
                ),
                FormSwitch(
                  label: 'Order whole packs',
                  help: 'The reorder list rounds up to the pack the medicine was last bought in',
                  value: wholePacks,
                  onChanged: (v) {
                    wholePacks = v;
                    _touch(_pricing);
                  },
                ),
                FormRow(
                  label: 'Retail till sells in',
                  help: 'A medicine with packs starts as this on the till; each line can still be switched (/)',
                  controlWidth: 260,
                  child: Choice<bool>(
                    key: const Key('sell-retail'),
                    options: const [(false, 'Single units'), (true, 'Packs')],
                    value: retailPacks,
                    onChanged: (v) {
                      retailPacks = v;
                      _touch(_pricing);
                    },
                  ),
                ),
                FormRow(
                  label: 'Wholesale till sells in',
                  help: 'Packs means the largest pack. Stock is always counted in single units',
                  controlWidth: 260,
                  child: Choice<bool>(
                    key: const Key('sell-wholesale'),
                    options: const [(true, 'Packs'), (false, 'Single units')],
                    value: wholesalePacks,
                    onChanged: (v) {
                      wholesalePacks = v;
                      _touch(_pricing);
                    },
                  ),
                ),
                FormSwitch(
                  label: 'Set reorder levels automatically every week from sales',
                  help: 'Level = units sold a day × (delivery days + safety days). Only medicines that sold change',
                  value: autoLevels,
                  onChanged: (v) {
                    autoLevels = v;
                    _touch(_pricing);
                  },
                ),
                FormRow(
                  label: 'Use sales from the last, days',
                  controlWidth: 140,
                  child: FormText(controller: levelDays, digitsOnly: true, onChanged: (_) => _touch(_pricing)),
                ),
                FormRow(
                  label: 'Safety stock, extra days of sales',
                  controlWidth: 140,
                  child: FormText(controller: safetyDays, digitsOnly: true, onChanged: (_) => _touch(_pricing)),
                ),
              ],
            ),
            FormSection(
              title: _vatTitle,
              note: vatFromRxpos
                  ? 'Set for the whole pharmacy (Settings, VAT) and shared by every till.  Each medicine has a VAT category; prices here already '
                      'include VAT and the receipt shows how much of the total is VAT.'
                  : 'Each medicine has a VAT category: standard rate, zero-rated or exempt (most medicines are '
                      'exempt). Prices already include VAT; the receipt shows how much of the total is VAT.',
              unsaved: _unsaved.contains(_vatTitle),
              children: [
                FormRow(
                  label: 'VAT standard rate, %',
                  help: '0 if the pharmacy is not VAT-registered',
                  controlWidth: 140,
                  child: FormText(controller: vatRate, enabled: !vatFromRxpos, onChanged: (_) => _touch(_vatTitle)),
                ),
                FormRow(
                  label: 'Medicines not classified yet',
                  help: 'The VAT category of a medicine until one is chosen for it',
                  controlWidth: 260,
                  child: DropdownButton<TaxCategory>(
                    isExpanded: true,
                    value: vatDefault,
                    items: [for (final c in TaxCategory.values) DropdownMenuItem(value: c, child: Text(_vat.label(c)))],
                    onChanged: vatFromRxpos
                        ? null
                        : (v) {
                            setState(() => vatDefault = v ?? vatDefault);
                            _touch(_vatTitle);
                          },
                  ),
                ),
              ],
            ),
          ]),
        ),
        const SizedBox(width: 24),
        Container(
          width: st.width == 32 ? 340 : 470,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Palette.paperSurround,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Preview · ${st.width == 32 ? '58 mm' : '80 mm'} paper, drawn to scale', style: TextStyle(fontSize: 15, color: Palette.quiet)),
            const SizedBox(height: 10),
            Expanded(
              child: SingleChildScrollView(child: Center(child: ReceiptPaper(lines: preview, width: st.width))),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// How each payment type reads in Settings, as RxPOS words them.
String payTypeWords(PayMethod m) => switch (m) {
      PayMethod.cash => 'Cash',
      PayMethod.mobileMoney => 'Mobile Money',
      PayMethod.credit => 'Credit',
      PayMethod.card => 'Other',
    };
