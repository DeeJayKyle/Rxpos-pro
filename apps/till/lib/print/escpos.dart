import 'dart:convert';
import 'dart:typed_data';

/// Builds the bytes that thermal receipt printers understand (ESC/POS, the language nearly all of them speak).
/// Text is sent as plain ASCII: letters a printer can't show become their nearest plain form, or '?'.
class EscPos {
  final _b = BytesBuilder(copy: false);

  static const _esc = 0x1b;
  static const _gs = 0x1d;

  EscPos() {
    _b.add([_esc, 0x40]); // reset the printer
    _b.add([_esc, 0x74, 0]); // code page 437, the one every printer has
  }

  EscPos align(Align a) {
    _b.add([_esc, 0x61, a.index]);
    return this;
  }

  EscPos bold(bool on) {
    _b.add([_esc, 0x45, on ? 1 : 0]);
    return this;
  }

  /// Double width and height, for the pharmacy name and the total.
  EscPos big(bool on) {
    _b.add([_gs, 0x21, on ? 0x11 : 0x00]);
    return this;
  }

  EscPos text(String s) {
    _b.add(asciiOnly(s));
    _b.addByte(0x0a);
    return this;
  }

  EscPos feed(int lines) {
    _b.add([_esc, 0x64, lines.clamp(0, 255)]);
    return this;
  }

  /// Feeds past the cutter, then cuts most of the way, so the receipt doesn't fall on the floor.
  EscPos cut() {
    _b.add([_gs, 0x56, 0x42, 0x03]);
    return this;
  }

  /// Opens a cash drawer plugged into the printer (pin 2, 50 ms on, 500 ms off).
  EscPos openDrawer() {
    _b.add([_esc, 0x70, 0x00, 0x19, 0xfa]);
    return this;
  }

  Uint8List bytes() => _b.toBytes();

  static const _plain = {
    '‘': "'", '’': "'", '“': '"', '”': '"', '–': '-', '—': '-', '−': '-', '…': '...', '×': 'x', '·': '-',
    'é': 'e', 'è': 'e', 'ê': 'e', 'á': 'a', 'à': 'a', 'â': 'a', 'í': 'i', 'ó': 'o', 'ô': 'o', 'ú': 'u', 'ü': 'u',
    'ç': 'c', 'ñ': 'n', 'É': 'E', 'µ': 'u', '°': 'o', ' ': ' ',
  };

  static List<int> asciiOnly(String s) {
    final out = StringBuffer();
    for (final r in s.runes) {
      final ch = String.fromCharCode(r);
      if (r >= 0x20 && r < 0x7f) {
        out.write(ch);
      } else {
        out.write(_plain[ch] ?? '?');
      }
    }
    return ascii.encode(out.toString());
  }
}

enum Align { left, center, right }
