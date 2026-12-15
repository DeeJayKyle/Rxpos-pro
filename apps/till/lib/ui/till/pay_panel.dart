import 'package:flutter/material.dart';
import '../../core/device.dart';
import 'package:flutter/services.dart';

import '../../core/money.dart';
import '../../data/database.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';

const _altDigits = [
  LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5,
  LogicalKeyboardKey.digit6, LogicalKeyboardKey.digit7, LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit9,
];

/// Taking payment: cash with quick amounts and change, or mobile money, card or credit, and splits between them.
class PayPanel extends StatefulWidget {
  const PayPanel({
    super.key,
    required this.number,
    required this.total,
    required this.hasCustomer,
    required this.settings,
    required this.onBack,
    required this.onComplete,
    this.onTender,
    this.dueLabel = 'Total due',
    this.pad,
    this.askPhone,
    this.clientPhone = '',
    this.startWith = 0,
  });

  /// Which of the pharmacy's payment methods to start on (Alt+1…9 at the till, as in RxPOS).
  final int startWith;

  /// Asks the client's phone to approve [amount] by Mobile Money (through the RxPOS cloud, when this till is linked to
  /// it) and waits; returns the network's transaction id. Null: not offered here.
  final Future<String> Function(String phone, int amount)? askPhone;

  /// The client's number, to start from.
  final String clientPhone;

  /// Touch screen mode: the number pad beside the panel, whose keys type the amount.
  final PadKeys? pad;

  final String dueLabel; // "Client pays" when an insurer pays part

  final String number;
  final int total;
  final bool hasCustomer;
  final Settings settings;
  final VoidCallback onBack;

  /// Saves the sale; returns an error message, or null when saved.
  final String? Function(Tender tender, {required bool print, required bool drawer}) onComplete;

  /// Told what is paid so far, for the screen that faces the client.
  final ValueChanged<Tender>? onTender;

  @override
  State<PayPanel> createState() => _PayPanelState();
}

class _PayPanelState extends State<PayPanel> {
  final amount = TextEditingController();
  final reference = TextEditingController();
  late final FocusNode amountFocus = FocusNode(onKeyEvent: _onKey);
  late PayOption option = _methods[widget.startWith.clamp(0, _methods.length - 1)];
  PayMethod get method => option.method;
  final parts = <PaymentPart>[];
  late bool print = widget.settings.printReceipt;
  late bool drawer = widget.settings.openDrawer;
  String? error;
  String? asking; // waiting for the client's phone

  @override
  void initState() {
    super.initState();
    amount.addListener(() => setState(() => error = null));
    widget.pad?.addListener(_padPressed);
    // autofocus alone is not enough: the till's search box still holds the focus while the screens swap
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) amountFocus.requestFocus();
    });
  }

  @override
  void didUpdateWidget(PayPanel old) {
    super.didUpdateWidget(old);
    if (old.pad != widget.pad) {
      old.pad?.removeListener(_padPressed);
      widget.pad?.addListener(_padPressed);
    }
  }

  @override
  void dispose() {
    widget.pad?.removeListener(_padPressed);
    amount.dispose();
    reference.dispose();
    amountFocus.dispose();
    super.dispose();
  }

  /// The pharmacy's payment methods by name, cash first when none is named first.
  List<PayOption> get _methods {
    final l = widget.settings.payOptions;
    return l.any((o) => o.method == PayMethod.cash) ? l : [const PayOption(PayMethod.cash), ...l];
  }

  List<int> get _quick => [_left, ...widget.settings.quickCash].take(5).toList();

  int get _committed => parts.fold(0, (a, p) => a + p.tendered);
  int get _left => widget.total - _committed > 0 ? widget.total - _committed : 0;

  /// What the box holds; empty means the exact amount still due.
  int get _entered => parseShillings(amount.text) ?? _left;

  PaymentPart get _current => PaymentPart(method, _entered, reference: reference.text.trim(), name: option.name.trim());
  Tender get tender => Tender(widget.total, [...parts, if (_entered > 0) _current]);

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.escape) {
      widget.onBack();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      _complete();
      return KeyEventResult.handled;
    }
    // Alt+1…9 picks the pharmacy's payment method by its place, as in RxPOS.
    if (HardwareKeyboard.instance.isAltPressed) {
      final n = _altDigits.indexOf(k);
      if (n >= 0 && n < _methods.length) {
        _choose(_methods[n]);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    switch (e.character?.toLowerCase()) {
      case 's':
        _split();
        return KeyEventResult.handled;
      case 'c':
        _chooseType(PayMethod.cash);
        return KeyEventResult.handled;
      case 'm':
        _chooseType(PayMethod.mobileMoney);
        return KeyEventResult.handled;
      case 'k':
        _chooseType(PayMethod.card);
        return KeyEventResult.handled;
      case 'r':
        _chooseType(PayMethod.credit);
        return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// A key picks the next method of its type (C cash, M mobile money, K card and others, R credit).
  void _chooseType(PayMethod m) {
    final of = _methods.where((o) => o.method == m).toList();
    if (of.isEmpty) return;
    final i = of.indexOf(option);
    _choose(of[(i + 1) % of.length]);
  }

  void _choose(PayOption o) {
    if (!_methods.contains(o)) return;
    final m = o.method;
    setState(() {
      option = o;
      amount.text = m == PayMethod.cash ? '' : shillings(_left);
      reference.clear();
      error = null;
    });
    amountFocus.requestFocus();
  }

  /// Mobile Money through the network: the client approves on their phone and the transaction id fills itself in.
  Future<void> _askPhone() async {
    final pay = _entered;
    final typed = TextEditingController(text: widget.clientPhone);
    final phone = await showGlass<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Ask for UGX ${shillings(pay)} by Mobile Money'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('The client gets a message on their phone and approves it with their PIN.'),
            const SizedBox(height: 12),
            TextField(
              controller: typed,
              autofocus: true,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Client’s mobile money number', hintText: '0772 123456'),
              onSubmitted: (v) => Navigator.pop(d, v.trim()),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, typed.text.trim()), child: const Text('Ask the phone')),
        ],
      ),
    );
    typed.dispose();
    if (phone == null || phone.isEmpty || !mounted) return;
    setState(() {
      asking = 'Asked $phone for UGX ${shillings(pay)}. The client approves on their phone.';
      error = null;
    });
    try {
      final txid = await widget.askPhone!(phone, pay);
      if (!mounted) return;
      setState(() {
        asking = null;
        _setAmount(pay);
        reference.text = txid;
      });
      notify(context, 'Mobile Money received: UGX ${shillings(pay)} (transaction $txid). Complete the sale.');
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        asking = null;
        error = '$e';
      });
    }
  }

  void _setAmount(int v) {
    amount.text = shillings(v);
    amount.selection = TextSelection.collapsed(offset: amount.text.length);
    amountFocus.requestFocus();
  }

  void _padPressed() {
    final k = widget.pad?.last;
    if (k != null) _pad(k);
  }

  /// A key of the on-screen pad: a digit, '00', or 'back'.
  void _pad(String k) {
    final digits = amount.text.replaceAll(',', '');
    final next = k == 'back' ? (digits.isEmpty ? '' : digits.substring(0, digits.length - 1)) : digits + k;
    final v = int.tryParse(next);
    amount.text = v == null || v == 0 ? '' : shillings(v);
    amount.selection = TextSelection.collapsed(offset: amount.text.length);
  }

  /// Keeps what is entered as one part and moves on to the next method for the rest.
  void _split() {
    final v = _entered;
    if (v <= 0 || v >= _left) {
      setState(() => error = 'To split, enter less than the UGX ${shillings(_left)} still due, then press S');
      return;
    }
    setState(() {
      parts.add(_current);
      final used = parts.map((p) => p.label).toSet();
      option = _methods.firstWhere((o) => !used.contains(o.label), orElse: () => _methods.first);
      amount.text = method == PayMethod.cash ? '' : shillings(_left);
      reference.clear();
    });
    amountFocus.requestFocus();
  }

  void _complete() {
    final t = tender;
    String? problem;
    if (t.nonCashTooMuch) {
      problem = 'Mobile money, card and credit cannot be more than the total';
    } else if (!t.paid) {
      problem = 'UGX ${shillings(t.due)} is still due';
    } else if (t.parts.any((p) => p.method == PayMethod.credit) && !widget.hasCustomer) {
      problem = 'Credit needs a customer: Esc, then Alt+C to pick one';
    }
    problem ??= widget.onComplete(t, print: print, drawer: drawer);
    if (problem != null) setState(() => error = problem);
  }

  @override
  Widget build(BuildContext context) {
    final told = widget.onTender;
    if (told != null) {
      final t = tender;
      WidgetsBinding.instance.addPostFrameCallback((_) => told(t));
    }
    final t = tender;
    final cash = method == PayMethod.cash;
    return Panel(
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(widget.number == 'Practice' ? 'Pay the practice sale' : 'Pay sale ${widget.number}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600))),
          TextButton(onPressed: widget.onBack, child: Text('Esc to go back', style: TextStyle(color: Palette.quiet))),
        ]),
        const SizedBox(height: 10),
        Text(widget.dueLabel, style: TextStyle(fontSize: 16, color: Palette.quiet)),
        Text('UGX ${shillings(widget.total)}', style: const TextStyle(fontSize: 42, fontWeight: FontWeight.w700, letterSpacing: -0.5)),
        const SizedBox(height: 12),
        Row(children: [
          for (final m in _methods) ...[
            Expanded(child: TillButton(label: m.label, selected: m == option, height: 48, onPressed: () => _choose(m))),
            if (m != _methods.last) const SizedBox(width: 6),
          ],
        ]),
        const SizedBox(height: 14),
        Text(cash ? '${option.label} received' : '${option.label} amount', style: TextStyle(fontSize: 16, color: Palette.quiet)),
        const SizedBox(height: 8),
        TextField(
          controller: amount,
          focusNode: amountFocus,
          autofocus: true,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9]')), _ThousandsFormatter()],
          style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600),
          decoration: InputDecoration(
            hintText: shillings(_left),
            hintStyle: TextStyle(fontSize: 30, color: Palette.faint, fontWeight: FontWeight.w400),
            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: Palette.line, width: 1.5)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: Palette.accent, width: 2.2)),
          ),
        ),
        const SizedBox(height: 12),
        if (cash)
          Row(children: [
            for (final (i, v) in _quick.indexed) ...[
              Expanded(
                child: TillButton(
                  label: i == 0 ? 'Exact' : shillings(v),
                  height: 48,
                  selected: parseShillings(amount.text) == v,
                  onPressed: () => _setAmount(v),
                ),
              ),
              if (i < _quick.length - 1) const SizedBox(width: 10),
            ],
          ])
        else ...[
          if (method == PayMethod.mobileMoney && widget.askPhone != null) ...[
            Row(children: [
              OutlinedButton.icon(
                icon: asking == null
                    ? const Icon(Icons.phone_android, size: 18)
                    : const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                label: Text(asking == null ? 'Ask the client’s phone' : 'Waiting for the client…'),
                onPressed: asking == null ? _askPhone : null,
              ),
              const SizedBox(width: 10),
              if (asking != null) Expanded(child: Text(asking!, style: TextStyle(fontSize: 14, color: Palette.quiet))),
            ]),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: reference,
            decoration: InputDecoration(
              labelText: switch (method) {
                PayMethod.credit => 'Note (optional)',
                PayMethod.mobileMoney => 'Transaction ID from the message',
                _ => 'Transaction reference (optional)',
              },
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onSubmitted: (_) => _complete(),
          ),
        ],
        const SizedBox(height: 16),
        AnimatedSwitcher(
          duration: Motion.fast,
          child: t.paid
              ? _MoneyBox(key: const ValueKey('change'), label: 'Change to give', amount: t.change, good: true)
              : _MoneyBox(key: const ValueKey('due'), label: 'Still due', amount: t.due, good: false),
        ),
        const SizedBox(height: 16),
        Text('Payment parts', style: TextStyle(fontSize: 16, color: Palette.quiet)),
        const SizedBox(height: 8),
        for (final (i, p) in [...parts, if (_entered > 0) _current].indexed)
          _PartRow(
            label: p.label,
            amount: p.tendered,
            onRemove: i < parts.length ? () => setState(() => parts.removeAt(i)) : null,
          ),
        const SizedBox(height: 6),
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: _split,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            decoration: BoxDecoration(
              border: Border.all(color: Palette.line, style: BorderStyle.solid),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text('+ Split: add mobile money, card or credit (S)', style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
          ),
        ),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(error!, style: TextStyle(fontSize: 15.5, color: Palette.warn, fontWeight: FontWeight.w500)),
          ),
        Row(children: [
          Expanded(child: _Toggle(label: 'Print receipt', value: print, onChanged: (v) => setState(() => print = v))),
          Expanded(child: _Toggle(label: 'Open cash drawer', value: drawer, onChanged: (v) => setState(() => drawer = v))),
        ]),
        const SizedBox(height: 14),
        TillButton(label: keyless('Complete sale (Enter)'), primary: true, height: 64, fontSize: 22, onPressed: _complete),
      ]),
    );
  }
}

/// The keys pressed on the on-screen number pad, passed to whichever amount box is listening.
class PadKeys extends ChangeNotifier {
  String? last;
  void press(String key) {
    last = key;
    notifyListeners();
  }
}

/// 7 8 9 / 4 5 6 / 1 2 3 / 00 0 ⌫, big enough for a finger. The keys share the height it is given.
class NumberPad extends StatelessWidget {
  const NumberPad({super.key, required this.onKey});
  final ValueChanged<String> onKey;
  static const _rows = [
    ['7', '8', '9'],
    ['4', '5', '6'],
    ['1', '2', '3'],
    ['00', '0', 'back'],
  ];
  @override
  Widget build(BuildContext context) => Column(children: [
        for (final row in _rows)
          Expanded(
            child: Padding(
            padding: EdgeInsets.only(bottom: row == _rows.last ? 0 : 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final k in row) ...[
                Expanded(
                  child: Semantics(
                    button: true,
                    label: k == 'back' ? 'Delete the last digit' : k,
                    child: Material(
                      color: Palette.card,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        key: ValueKey('pad $k'),
                        borderRadius: BorderRadius.circular(12),
                        canRequestFocus: false,
                        onTap: () => onKey(k),
                        child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: Palette.line)),
                          child: k == 'back'
                              ? Icon(Icons.backspace_outlined, size: 32, color: Palette.ink)
                              : Text(k, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ),
                  ),
                ),
                if (k != row.last) const SizedBox(width: 12),
              ],
            ]),
          ),
          ),
      ]);
}

class _MoneyBox extends StatelessWidget {
  const _MoneyBox({super.key, required this.label, required this.amount, required this.good});
  final String label;
  final int amount;
  final bool good;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        decoration: BoxDecoration(
          color: good ? Palette.goodSoft : const Color(0xFFFBEAE8),
          border: Border.all(color: good ? Palette.good : Palette.warn, width: 1.6),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Text(label, style: const TextStyle(fontSize: 17)),
          const Spacer(),
          Text('UGX ${shillings(amount)}', style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w700)),
        ]),
      );
}

class _PartRow extends StatelessWidget {
  const _PartRow({required this.label, required this.amount, this.onRemove});
  final String label;
  final int amount;
  final VoidCallback? onRemove;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
        decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          Text(label, style: const TextStyle(fontSize: 16)),
          const Spacer(),
          Text(shillings(amount), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          if (onRemove != null) ...[
            const SizedBox(width: 8),
            InkWell(onTap: onRemove, child: Icon(Icons.close, size: 18, color: Palette.quiet)),
          ],
        ]),
      );
}

class _Toggle extends StatelessWidget {
  const _Toggle({required this.label, required this.value, required this.onChanged});
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => Row(children: [
        Switch(value: value, onChanged: onChanged),
        const SizedBox(width: 8),
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16))),
      ]);
}

/// Shows 20000 as 20,000 while it is typed.
class _ThousandsFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(',', '');
    if (digits.isEmpty) return newValue.copyWith(text: '');
    final v = int.tryParse(digits.length > 12 ? digits.substring(0, 12) : digits) ?? 0;
    final text = shillings(v);
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}
