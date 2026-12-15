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

/// RxPOS's "G then a letter" keys (its keymap.ts), on RxPos Pro's pages.
const goLetters = <String, String>{
  'D': 'reports.dashboard',
  'C': 'sales.customers',
  'U': 'money.suppliers',
  'N': 'sales.insurers',
  'M': 'stock.medicines',
  'P': 'stock.purchases',
  'X': 'stock.expiry',
  'H': 'money.shifts',
  'E': 'money.expenses',
  'R': 'reports.sales',
  'T': 'settings.home',
};

const _goNames = {
  'D': 'Dashboard', 'C': 'Customers', 'U': 'Suppliers', 'N': 'Insurers', 'M': 'Medicine list', 'P': 'Purchases',
  'X': 'Expiring / expired', 'H': 'Shifts & cash-up', 'E': 'Expenses', 'R': 'Reports', 'T': 'Settings',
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
                _head('Pages'),
                if (mayOpen(session, 'sell.till')) _row('F2 / F3', 'Till (retail / wholesale)'),
                if (mayOpen(session, 'stock.receive')) _row('F4', 'Add stock'),
                if (mayOpen(session, 'sales.history')) _row('F6', 'Sales history'),
                if (mayOpen(session, 'stock.medicines')) _row('F7', 'Inventory'),
                for (final e in goLetters.entries)
                  if (mayOpen(session, e.value)) _row('G then ${e.key}', _goNames[e.key]!),
                const SizedBox(height: 10),
                _head('Anywhere'),
                _row('Ctrl + K', 'Search and commands'),
                _row('?', 'Keyboard and mouse help'),
                _row('Alt + ← / →', 'Back / forward'),
                _row('F5 or Ctrl + R', 'Sync now'),
                _row('Ctrl + L', 'Lock'),
                for (var i = 0; i < v.length && i < 9; i++) _row('Alt + ${i + 1}', v[i].title),
                const SizedBox(height: 10),
                _head('Lists'),
                _row('↑ ↓, Home, End', 'Move between rows'),
                _row('Enter or click', 'Open the row'),
                _row('Right-click', 'Edit, copy or delete the row'),
                _row('E, Del, Ctrl + C', 'Edit, delete or copy the row'),
                _row('N   or   /', 'Add a new one, or search the list'),
              ]),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _head('At the till'),
                _row('F8', 'Back to the search box'),
                _row('F9 or Ctrl + Enter', 'Charge'),
                _row('F10', 'Save as a quote (proforma)'),
                _row('Alt + H', 'Hold the sale, serve the next'),
                _row('Alt + C', 'Find a client'),
                _row('Alt + D', 'Discount'),
                _row('Alt + I', 'Insurance'),
                _row('Alt + T', 'Returns'),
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
