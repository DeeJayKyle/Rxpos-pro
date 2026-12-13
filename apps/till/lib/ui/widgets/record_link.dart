import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/app_state.dart';
import '../theme.dart';

/// Records waiting to be shown by the page that holds them: page id to record id. A link sets one and opens the page;
/// the page takes it when it opens and shows that record in its side panel.
final _waiting = <String, String>{};

/// The record a page was opened for, if any (taken once).
String? takeRecord(String page) => _waiting.remove(page);

/// Opens [page] with record [id] showing in its side panel.
void openRecord(WidgetRef ref, String page, String id) {
  _waiting[page] = id;
  ref.read(pageProvider.notifier).open(page);
}

/// Opens the customer named [name] on the Customers page.
void openCustomerNamed(WidgetRef ref, String name) {
  final id = ref.read(databaseProvider).select('SELECT id FROM customer WHERE name = ? ORDER BY active DESC LIMIT 1', [name]).firstOrNull?['id'];
  if (id is String) openRecord(ref, 'sales.customers', id);
}

/// Opens the supplier named [name] on the Suppliers page.
void openSupplierNamed(WidgetRef ref, String name) {
  final id = ref.read(databaseProvider).select('SELECT id FROM supplier WHERE name = ? ORDER BY active DESC LIMIT 1', [name]).firstOrNull?['id'];
  if (id is String) openRecord(ref, 'money.suppliers', id);
}

/// A name that opens its record: the look's accent, underlined while the mouse is on it.
class RecordLink extends StatefulWidget {
  const RecordLink(this.text, {super.key, required this.onTap, this.style, this.tooltip});
  final String text;
  final VoidCallback onTap;
  final TextStyle? style;
  final String? tooltip;

  @override
  State<RecordLink> createState() => _RecordLinkState();
}

class _RecordLinkState extends State<RecordLink> {
  bool hover = false;

  @override
  Widget build(BuildContext context) {
    final base = widget.style ?? const TextStyle(fontSize: 15.5);
    final link = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: base.copyWith(
            color: Palette.accent,
            decoration: hover ? TextDecoration.underline : TextDecoration.none,
            decorationColor: Palette.accent,
          ),
        ),
      ),
    );
    return widget.tooltip == null ? link : Tooltip(message: widget.tooltip!, waitDuration: const Duration(milliseconds: 500), child: link);
  }
}
