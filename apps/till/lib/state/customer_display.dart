import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/money.dart';
import 'cart.dart';
import 'package:flutter/services.dart';

import '../core/device.dart';

/// What the screen facing the client shows. It holds no records and can change nothing.
class DisplayView {
  const DisplayView.idle(this.pharmacy, {this.hours = '', this.logo = '', this.featured = const []})
      : kind = 'idle',
        lines = const [],
        discount = 0,
        total = 0,
        paid = 0,
        change = 0;

  const DisplayView({
    required this.kind,
    required this.pharmacy,
    this.lines = const [],
    this.discount = 0,
    this.total = 0,
    this.paid = 0,
    this.change = 0,
    this.hours = '',
    this.logo = '',
    this.featured = const [],
  });

  /// The sale as it is built, and while the client pays.
  /// [hours] and [logo] (a [ReceiptLogo] encoded) are only sent while no sale is open: that is when the screen shows them.
  factory DisplayView.sale(String pharmacy, Cart cart,
      {Tender? tender, String hours = '', String logo = '', List<(String, String, int)> featured = const []}) {
    final f = cart.figures;
    return DisplayView(
      kind: cart.isEmpty ? 'idle' : (tender == null ? 'sale' : 'paying'),
      pharmacy: pharmacy,
      lines: [
        for (var i = 0; i < cart.lines.length; i++)
          (cart.lines[i].name, units(cart.lines[i].qty, cart.lines[i].unit), f.lines[i].gross),
      ],
      discount: f.discount,
      total: cart.clientDue,
      paid: tender?.received ?? 0,
      change: tender?.change ?? 0,
      hours: cart.isEmpty ? hours : '',
      logo: cart.isEmpty ? logo : '',
      featured: cart.isEmpty ? featured : const [],
    );
  }

  final String kind; // idle, sale, paying, done
  final String pharmacy;
  final List<(String, String, int)> lines; // name, quantity, amount
  final int discount;
  final int total;
  final int paid;
  final int change;
  final String hours;
  final String logo;

  /// While no sale is open, when the pharmacy shows its "shop window": medicines in stock (name, detail, price).
  final List<(String, String, int)> featured;

  Map<String, Object?> toJson() => {
        'kind': kind,
        'pharmacy': pharmacy,
        'lines': [for (final l in lines) [l.$1, l.$2, l.$3]],
        'discount': discount,
        'total': total,
        'paid': paid,
        'change': change,
        if (hours.isNotEmpty) 'hours': hours,
        if (logo.isNotEmpty) 'logo': logo,
        if (featured.isNotEmpty) 'featured': [for (final f in featured) [f.$1, f.$2, f.$3]],
      };

  static DisplayView fromJson(Map<String, Object?> j) => DisplayView(
        kind: j['kind']! as String,
        pharmacy: j['pharmacy']! as String,
        lines: [
          for (final l in (j['lines']! as List<Object?>).cast<List<Object?>>()) (l[0]! as String, l[1]! as String, l[2]! as int),
        ],
        discount: j['discount']! as int,
        total: j['total']! as int,
        paid: j['paid']! as int,
        change: j['change']! as int,
        hours: j['hours'] as String? ?? '',
        logo: j['logo'] as String? ?? '',
        featured: [
          for (final f in (j['featured'] as List<Object?>? ?? const []).cast<List<Object?>>()) (f[0]! as String, f[1]! as String, f[2]! as int),
        ],
      );
}

/// The till's side: a link on this PC only (127.0.0.1). The display window connects and is sent each change.
class CustomerDisplayLink {
  ServerSocket? _server;
  final _clients = <Socket>[];
  String _last = '';
  Process? _window;
  bool _onTablet = false;

  bool get open => _window != null || _onTablet;

  /// Opens the client's screen as a second window of the same program.
  Future<String?> show() async {
    if (open) return null;
    try {
      _server ??= await ServerSocket.bind(InternetAddress.loopbackIPv4, 0)
        ..listen((s) {
          _clients.add(s);
          if (_last.isNotEmpty) s.write(_last);
          s.listen((_) {}, onDone: () => _clients.remove(s), onError: (_) => _clients.remove(s));
        });
      if (onAndroid) {
        // a tablet's second, customer-facing display (android/.../MainActivity.kt)
        await const MethodChannel('rxpos/display').invokeMethod<void>('open', {'port': _server!.port});
        _onTablet = true;
        return null;
      }
      final p = await Process.start(Platform.resolvedExecutable, ['--customer-display', '--port=${_server!.port}']);
      _window = p;
      unawaited(p.exitCode.then((_) => _window = null));
      return null;
    } on PlatformException catch (e) {
      return e.message ?? 'The client screen did not open';
    } on Object catch (e) {
      return 'The client screen did not open: $e';
    }
  }

  void close() {
    _window?.kill();
    _window = null;
    if (_onTablet) unawaited(const MethodChannel('rxpos/display').invokeMethod<void>('close'));
    _onTablet = false;
  }

  void push(DisplayView v) {
    final line = '${jsonEncode(v.toJson())}\n';
    if (line == _last) return;
    _last = line;
    for (final c in [..._clients]) {
      try {
        c.write(line);
      } on Object {
        _clients.remove(c);
      }
    }
  }
}

/// The display window's side: reads the till's views as they come, and tries again if the till restarts.
Stream<DisplayView> displayFeed(int port) async* {
  while (true) {
    try {
      final s = await Socket.connect(InternetAddress.loopbackIPv4, port);
      await for (final line in s.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter())) {
        yield DisplayView.fromJson((jsonDecode(line) as Map).cast<String, Object?>());
      }
    } on Object {
      // the till is not there yet, or went away
    }
    await Future<void>.delayed(const Duration(seconds: 2));
  }
}
