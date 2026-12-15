import 'package:flutter/material.dart';

import 'widgets/table.dart' show SearchBox;

// The cloud's list keys on every page (its keymap.ts): N adds a new one and / goes to the page's search. Each page
// keeps its own "New …" or "Add …" button and search box, so these find them on the page as it stands.

/// The words on a button, as one line.
String _words(Element e) {
  final out = StringBuffer();
  void visit(Element c) {
    final w = c.widget;
    if (w is Text) out.write('${w.data ?? w.textSpan?.toPlainText() ?? ''} ');
    c.visitChildElements(visit);
  }

  visit(e);
  return out.toString().trim();
}

final _newWords = RegExp(r'^(New|Add)\b');

/// Presses the page's own button for a new one (New medicine, Add supplier…). False when the page has none.
bool pressNewButton(BuildContext page) {
  VoidCallback? found;
  void visit(Element e) {
    if (found != null) return;
    final w = e.widget;
    if (w is ButtonStyleButton && w.onPressed != null && (w is FilledButton || w is ElevatedButton || w is OutlinedButton)) {
      if (_newWords.hasMatch(_words(e))) {
        found = w.onPressed;
        return;
      }
    }
    e.visitChildElements(visit);
  }

  (page as Element).visitChildElements(visit);
  found?.call();
  return found != null;
}

/// Puts the cursor in the page's search box. False when the page has none.
bool focusPageSearch(BuildContext page) {
  FocusNode? found;
  void visit(Element e) {
    if (found != null) return;
    if (e.widget is SearchBox) {
      void inner(Element c) {
        if (found != null) return;
        if (c.widget is EditableText) {
          found = (c.widget as EditableText).focusNode;
          return;
        }
        c.visitChildElements(inner);
      }

      e.visitChildElements(inner);
      return;
    }
    e.visitChildElements(visit);
  }

  (page as Element).visitChildElements(visit);
  found?.requestFocus();
  return found != null;
}
