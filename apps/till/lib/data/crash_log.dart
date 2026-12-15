import 'dart:io' show Platform;

import '../core/clock.dart';
import 'database.dart';
import 'sales.dart' show newId;

/// Problems this device met, kept on the device for support. Errors are saved with their message, where in the code
/// they happened, the page and the build. Emails, phone numbers and long numbers are scrubbed out first, so a report
/// never carries a customer, a patient or a sale. The same error is kept once a day, and at most [keep] reports wait.
class CrashLog {
  CrashLog(this.db);
  final AppDatabase db;

  static const keep = 20;
  static const build = String.fromEnvironment('APP_VERSION', defaultValue: '1.1.0');

  /// The page open now, set by the shell, so a report says where it happened.
  static String currentPage = '';

  /// Noise that is not a fault of the app.
  static const _ignore = ['ResizeObserver loop', 'Script error', 'Load failed'];

  /// Takes out what could name a person: email addresses, phone numbers and any run of 7 or more digits.
  static String scrub(String s) => s
      .replaceAll(RegExp(r'[\w.+-]+@[\w-]+(\.[\w-]+)+'), '[email]')
      .replaceAll(RegExp(r'\+?\d[\d \-]{6,}\d'), '[number]');

  static String get platform {
    try {
      return '${Platform.operatingSystem} ${Platform.operatingSystemVersion}'.trim();
    } catch (_) {
      return '';
    }
  }

  /// Saves an error the app caught. Gives false when it was left out: noise, or already kept today.
  bool record(Object error, StackTrace? stack, {String kind = 'error', DateTime? now}) {
    final at = now ?? DateTime.now();
    final message = scrub('$error'.trim());
    if (message.isEmpty || _ignore.any(message.contains)) return false;
    final short = message.length > 500 ? message.substring(0, 500) : message;
    final day = dayOf(at);
    final seen = db.select('SELECT 1 FROM crash_report WHERE day = ? AND message = ? AND kind <> ? LIMIT 1', [day, short, 'sent_by_hand']);
    if (seen.isNotEmpty) return false;
    final trace = scrub(stack?.toString() ?? '');
    _save(kind, short, trace.length > 4000 ? trace.substring(0, 4000) : trace, '', at);
    return true;
  }

  /// A report a person sent from Get help. Always kept, even when it repeats an earlier one.
  void sendByHand(String note, {required DateTime now}) {
    final n = scrub(note.trim());
    _save('sent_by_hand', 'Problem report from Get help', '', n.length > 500 ? n.substring(0, 500) : n, now);
  }

  void _save(String kind, String message, String stack, String note, DateTime at) {
    db.transaction(() {
      db.execute(
          'INSERT INTO crash_report (id, kind, message, stack, page, build, platform, note, at, day) VALUES (?,?,?,?,?,?,?,?,?,?)',
          [newId(), kind, message, stack, currentPage, build, platform, note, at.millisecondsSinceEpoch, dayOf(at)]);
      // Only the newest reports wait: the oldest unsent ones go first.
      db.execute(
          'DELETE FROM crash_report WHERE sent_at IS NULL AND id NOT IN '
          '(SELECT id FROM crash_report WHERE sent_at IS NULL ORDER BY at DESC, rowid DESC LIMIT ?)',
          [keep]);
    });
  }

  List<CrashReport> list() => [
        for (final r in db.select('SELECT * FROM crash_report ORDER BY at DESC, rowid DESC LIMIT 50'))
          CrashReport(
            id: r['id'] as String,
            kind: r['kind'] as String,
            message: r['message'] as String,
            stack: r['stack'] as String,
            page: r['page'] as String,
            note: r['note'] as String,
            at: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
            sent: r['sent_at'] != null,
          ),
      ];

  int get waiting => db.select('SELECT count(*) n FROM crash_report WHERE sent_at IS NULL').first['n'] as int;

  /// Clears the list on this device.
  void clear() => db.execute('DELETE FROM crash_report');
}

class CrashReport {
  const CrashReport(
      {required this.id,
      required this.kind,
      required this.message,
      required this.stack,
      required this.page,
      required this.note,
      required this.at,
      required this.sent});
  final String id;
  final String kind;
  final String message;
  final String stack;
  final String page;
  final String note;
  final DateTime at;
  final bool sent;

  /// Where in the code: the first line of the trace that points at the app's own files, or else the first that is
  /// not in Dart or a package (a file: frame, as a debug build or a test gives).
  String get where {
    String clean(String l) => l.replaceFirst(RegExp(r'^#\d+\s+'), '').trim();
    final lines = stack.split('\n').where((l) => l.trim().isNotEmpty).toList();
    for (final l in lines) {
      if (l.contains('package:rxpos_pro/')) return clean(l);
    }
    for (final l in lines) {
      if (l.contains('file://') || (l.contains('.dart') && !l.contains('dart:') && !l.contains('package:'))) return clean(l);
    }
    return '';
  }
}
