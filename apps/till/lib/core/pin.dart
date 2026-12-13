import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// PINs are kept only as a salted PBKDF2-SHA256 hash. A 4 to 8 digit PIN can't resist someone who copies the
/// database file and tries every PIN, so the real protection is the lock after wrong tries and Windows' own sign-in;
/// the hash just means nobody can read a PIN out of the file or a backup.
const pinIterations = 10000;

bool validPin(String pin) => RegExp(r'^\d{4,8}$').hasMatch(pin);

/// Rejects PINs that everyone tries first.
String? weakPin(String pin) {
  if (!validPin(pin)) return 'A PIN is 4 to 8 digits';
  if (RegExp(r'^(\d)\1+$').hasMatch(pin)) return 'Pick a PIN that is not one digit repeated';
  const runs = '01234567890';
  const back = '09876543210';
  if (runs.contains(pin) || back.contains(pin)) return 'Pick a PIN that is not a run like 1234';
  return null;
}

String newSalt() {
  final r = Random.secure();
  return base64Encode(List<int>.generate(16, (_) => r.nextInt(256)));
}

String hashPin(String pin, String salt, {int iterations = pinIterations}) {
  final hmac = Hmac(sha256, utf8.encode(pin));
  final s = base64Decode(salt);
  final block = Uint8List(s.length + 4)
    ..setAll(0, s)
    ..setAll(s.length, [0, 0, 0, 1]);
  var u = hmac.convert(block).bytes;
  final out = Uint8List.fromList(u);
  for (var i = 1; i < iterations; i++) {
    u = hmac.convert(u).bytes;
    for (var j = 0; j < out.length; j++) {
      out[j] ^= u[j];
    }
  }
  return base64Encode(out);
}

/// Compares in constant time, so the time taken says nothing about how close a guess was.
bool samePin(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}
