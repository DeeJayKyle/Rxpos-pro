import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/catalog.dart';
import '../../state/app_state.dart';
import '../../state/cart.dart';
import '../../state/commands.dart';
import '../theme.dart';
import 'till_page.dart';

/// The command bar: type short commands for the sale, or a medicine's name to add it. The keyboard stays in it.
Future<void> showCommandBar(BuildContext context, TillPageState till) async {
  final action = await showDialog<CommandAction>(
    context: context,
    barrierColor: Colors.black26,
    builder: (_) => const _CommandBar(),
  );
  if (action == CommandAction.hold) till.hold();
  if (action == CommandAction.pay) await till.openPay();
  if (!till.mounted) return;
  till.focusSearch();
}

class _CommandBar extends ConsumerStatefulWidget {
  const _CommandBar();

  @override
  ConsumerState<_CommandBar> createState() => _CommandBarState();
}

class _CommandBarState extends ConsumerState<_CommandBar> {
  final text = TextEditingController();
  late final FocusNode focus = FocusNode(onKeyEvent: _onKey);
  List<ProductHit> hits = const [];
  int highlight = 0;
  String message = '';
  bool problem = false;

  @override
  void dispose() {
    text.dispose();
    focus.dispose();
    super.dispose();
  }

  void _changed(String v) {
    final t = v.trim();
    final isCommand = runCommand(t, ref.read(cartProvider), maxPct: 100) != null;
    setState(() {
      highlight = 0;
      hits = t.length < 2 || isCommand
          ? const []
          : ref.read(catalogProvider).search(t, dayOf(ref.read(clockProvider)()), limit: 30).where((p) => p.stock > 0 && p.kit == null).take(6).toList();
    });
  }

  void _run() {
    final t = text.text.trim();
    if (t.isEmpty) return;
    final cart = ref.read(cartProvider);
    final r = runCommand(t, cart, maxPct: ref.read(sessionProvider).maxDiscountPct);
    if (r == null) {
      if (hits.isEmpty) {
        setState(() {
          message = t.length < 2 ? 'Not a command. Try $commandHelp' : 'No medicine in stock matches "$t"';
          problem = true;
        });
        return;
      }
      _add(hits[highlight]);
      return;
    }
    if (r.action != null) {
      Navigator.pop(context, r.action);
      return;
    }
    if (r.cart != null) ref.read(cartProvider.notifier).set(r.cart!);
    setState(() {
      message = r.message;
      problem = !r.ok;
      if (r.ok) {
        text.clear();
        hits = const [];
      }
    });
  }

  void _add(ProductHit p) {
    final cart = ref.read(cartProvider);
    ref.read(cartProvider.notifier).set(cart.add(p, 1, pack: p.startPack(preferPacks: cart.priceList == PriceList.wholesale)));
    setState(() {
      message = 'Added ${p.name}';
      problem = false;
      text.clear();
      hits = const [];
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowDown && hits.isNotEmpty) {
      setState(() => highlight = (highlight + 1) % hits.length);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp && hits.isNotEmpty) {
      setState(() => highlight = (highlight - 1 + hits.length) % hits.length);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.tab) return KeyEventResult.handled; // the keyboard stays in the bar
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final cart = ref.watch(cartProvider);
    return Align(
      alignment: const Alignment(0, -0.6),
      child: Material(
        color: Palette.page,
        elevation: 12,
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: 720,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(
                controller: text,
                focusNode: focus,
                autofocus: true,
                onChanged: _changed,
                onSubmitted: (_) {
                  _run();
                  focus.requestFocus();
                },
                style: const TextStyle(fontSize: 19),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.keyboard_command_key),
                  hintText: 'A command, or a medicine to add',
                ),
              ),
              const SizedBox(height: 6),
              Text(message.isEmpty ? commandHelp : message,
                  style: TextStyle(fontSize: 14.5, color: problem ? Palette.warn : (message.isEmpty ? Palette.quiet : Palette.good))),
              if (hits.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (var i = 0; i < hits.length; i++)
                  InkWell(
                    onTap: () => _add(hits[i]),
                    child: Container(
                      color: i == highlight ? Palette.accentWash : null,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      child: Row(children: [
                        Expanded(child: Text(hits[i].name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500))),
                        Text('${shillings(hits[i].retailPrice)} · ${hits[i].stock} in stock',
                            style: const TextStyle(fontSize: 14.5, color: Palette.quiet)),
                      ]),
                    ),
                  ),
              ],
              const SizedBox(height: 12),
              const Divider(),
              if (cart.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('The sale is empty', style: TextStyle(color: Palette.quiet)),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: ListView(shrinkWrap: true, children: [
                    for (var i = 0; i < cart.lines.length; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(children: [
                          SizedBox(width: 34, child: Text('${i + 1}', style: const TextStyle(color: Palette.quiet))),
                          Expanded(child: Text(cart.lines[i].name, style: const TextStyle(fontSize: 15.5))),
                          Text('${cart.lines[i].qty} ${cart.lines[i].unit}${cart.lines[i].pctOff > 0 ? ' · ${cart.lines[i].pctOff}% off' : ''}',
                              style: const TextStyle(color: Palette.quiet)),
                          const SizedBox(width: 16),
                          SizedBox(
                            width: 100,
                            child: Text(shillings(cart.figures.lines[i].total),
                                textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w600)),
                          ),
                        ]),
                      ),
                  ]),
                ),
              if (cart.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Total UGX ${shillings(cart.figures.total)}',
                      textAlign: TextAlign.right, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
