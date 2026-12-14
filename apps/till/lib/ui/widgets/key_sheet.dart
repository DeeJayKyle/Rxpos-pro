import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/sales.dart' show Session;
import '../nav.dart';
import '../theme.dart';
import 'glass.dart';

/// Alt with a letter opens a page people use all day; Alt with a number opens that menu section's first page.
const altLetters = <String, (String, String)>{
  'C': ('sales.customers', 'Customers'),
  'D': ('reports.dashboard', 'Dashboard'),
  'R': ('reports.sales', 'Reports'),
  'H': ('sales.history', 'Sales history'),
  'M': ('stock.medicines', 'Medicines'),
};

const _digits = [
  LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6, LogicalKeyboardKey.digit7, LogicalKeyboardKey.digit8,
  LogicalKeyboardKey.digit9,
];

/// The page Alt + [key] opens for [session], or null when the key means nothing or the page is not theirs.
String? altPage(Session session, LogicalKeyboardKey key) {
  final n = _digits.indexOf(key);
  if (n >= 0) {
    final v = visibleSections(session);
    return n < v.length ? v[n].pages.first.id : null;
  }
  final letter = key.keyLabel.toUpperCase();
  final hit = altLetters[letter];
  if (hit == null) return null;
  return mayOpen(session, hit.$1) ? hit.$1 : null;
}

/// The sheet "?" opens: every keyboard shortcut in one place.
Future<void> showKeySheet(BuildContext context, Session session) {
  final v = visibleSections(session);
  return showGlass<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Keyboard shortcuts'),
      content: SizedBox(
        width: 620,
        child: SingleChildScrollView(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _head('Anywhere'),
                _row('F1', 'Open the till'),
                _row('Ctrl + K', 'Find a page, medicine or client'),
                _row('Ctrl + L', 'Lock the till'),
                _row('?', 'This list'),
                for (final e in altLetters.entries)
                  if (mayOpen(session, e.value.$1)) _row('Alt + ${e.key}', e.value.$2),
                const SizedBox(height: 10),
                _head('Menu sections'),
                for (var i = 0; i < v.length && i < 9; i++) _row('Alt + ${i + 1}', v[i].title),
              ]),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _head('At the till'),
                _row('F2', 'Hold the sale'),
                _row('F3', 'Pick the client'),
                _row('F4', 'Discount'),
                _row('F6', 'Insurance'),
                _row('F8', 'Returns'),
                _row('F9 or F12', 'Charge'),
                _row('F10', 'Save as a quote'),
                _row('Ctrl + J', 'Command bar'),
                const SizedBox(height: 10),
                _head('After a sale'),
                _row('P', 'Print the receipt'),
                _row('D', 'Receipt as PDF'),
                _row('E or W', 'Send by email or WhatsApp'),
                _row('F9', 'Record the prescription'),
                _row('Enter or Esc', 'Next sale'),
              ]),
            ),
          ]),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    ),
  );
}

Widget _head(String t) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(t, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
    );

Widget _row(String keys, String what) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        Container(
          width: 92,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Text(keys, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Palette.accent)),
        ),
        Expanded(child: Text(what, style: const TextStyle(fontSize: 13.5))),
      ]),
    );
