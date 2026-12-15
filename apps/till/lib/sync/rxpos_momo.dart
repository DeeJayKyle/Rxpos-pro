import 'dart:convert';

import '../data/database.dart';
import 'cloud.dart';
import 'rxpos_link.dart';

/// Mobile Money that was paid but never recorded as a sale, as the RxPOS apps recover it (RxPOS src/pages/POS.tsx,
/// worker/payments.ts): the client approved on their phone, then the till closed or lost the line before it saved.
///
/// The RxPOS cloud keeps every request with its basket. Every two minutes the till asks it for payments received with
/// no sale (`GET /api/pay/open`). A payment this till already saved a sale for is linked to that sale; the rest are
/// shown, and someone records the sale from the saved basket or marks the payment handled with a note
/// (`POST /api/pay/link`). One payment, one sale: the cloud refuses a second link, so two tills never record it twice.
class OpenPayment {
  const OpenPayment({
    required this.provider,
    required this.ref,
    required this.phone,
    required this.amount,
    required this.txid,
    required this.at,
    this.cashier = '',
    this.basket,
  });

  final String provider; // mtn or airtel
  final String ref;
  final String phone;
  final int amount;
  final String txid;
  final DateTime at;
  final String cashier;

  /// The sale as the till that asked the phone had it (RxPOS's cart shape), if it sent one.
  final Map<String, Object?>? basket;

  String get network => provider == 'airtel' ? 'Airtel Money' : 'MTN MoMo';

  /// What the till keeps as the payment's reference: the network's transaction id, or the request's own.
  String get reference => txid.isEmpty ? ref : txid;

  RxposPayment get request => RxposPayment(provider, ref);

  static OpenPayment? fromJson(Map<String, Object?> j) {
    final provider = '${j['provider'] ?? ''}';
    final ref = '${j['ref'] ?? ''}';
    if (provider.isEmpty || ref.isEmpty) return null;
    final amount = j['amount'];
    return OpenPayment(
      provider: provider,
      ref: ref,
      phone: '${j['phone'] ?? ''}',
      amount: amount is num ? amount.round() : int.tryParse('$amount') ?? 0,
      txid: '${j['txid'] ?? ''}',
      at: DateTime.tryParse('${j['createdAt'] ?? ''}')?.toLocal() ?? DateTime.now(),
      cashier: '${j['cashier'] ?? ''}',
      basket: j['basket'] is Map ? (j['basket']! as Map).cast<String, Object?>() : null,
    );
  }
}

/// The cloud says this payment is already recorded (another till got there first), or that it failed.
class PaymentTaken implements Exception {
  PaymentTaken(this.message);
  final String message;
  @override
  String toString() => message;
}

class MomoRecovery {
  MomoRecovery(this.db, this.transport);
  final AppDatabase db;
  final CloudTransport transport;

  static const every = Duration(minutes: 2);
  static const _queueKey = 'rxpos.pay_links';

  RxposAccount get _account => RxposAccount.read(db);
  Map<String, String> get _auth => {'authorization': 'Bearer ${_account.token}', 'content-type': 'application/json'};

  /// Payments received with no sale, oldest first. Throws [CloudOffline] when the cloud cannot be reached.
  Future<List<OpenPayment>> open() async {
    final account = _account;
    if (!account.ready) return const [];
    final reply = await transport.send('GET', account.endpoint('/api/pay/open'), headers: _auth);
    if (reply.status == 401) throw CloudOffline('Sign in to the cloud again (Settings, Cloud & Backups)');
    if (!reply.ok) throw CloudOffline(reply.error);
    return [
      for (final p in (reply.json['payments'] as List<Object?>? ?? const []))
        if (p is Map) ?OpenPayment.fromJson(p.cast<String, Object?>()),
    ];
  }

  /// Tells the cloud which sale records [p], or how it was handled ([note], 3 letters or more).
  /// Throws [PaymentTaken] when another sale or note already has it, [CloudOffline] when the cloud cannot be reached.
  Future<void> settle(RxposPayment p, {String? saleId, String? saleNumber, String? note}) async {
    final account = _account;
    if (!account.ready) throw CloudOffline('Link this till to the cloud first (Settings, Cloud & Backups)');
    final reply = await transport.send('POST', account.endpoint('/api/pay/link'),
        headers: _auth,
        body: utf8.encode(jsonEncode({
          'provider': p.provider, 'ref': p.ref, 'saleId': ?saleId, 'saleNumber': ?saleNumber, 'note': ?note,
        })));
    if (reply.status == 409) throw PaymentTaken(reply.error);
    if (reply.status == 401) throw CloudOffline('Sign in to the cloud again (Settings, Cloud & Backups)');
    if (!reply.ok) {
      if (reply.status >= 400 && reply.status < 500) throw PaymentTaken(reply.error);
      throw CloudOffline(reply.error);
    }
  }

  /// Links a payment to the sale that recorded it. When the cloud cannot be reached, the link is kept on this till and
  /// sent again with the next round, so the payment leaves the list everywhere once it can.
  Future<void> link(RxposPayment p, {required String saleId, required String saleNumber}) async {
    try {
      await settle(p, saleId: saleId, saleNumber: saleNumber);
    } on CloudOffline {
      _queue([..._queued().where((l) => l['ref'] != p.ref), {'provider': p.provider, 'ref': p.ref, 'saleId': saleId, 'saleNumber': saleNumber}]);
    } on PaymentTaken {
      // Another sale has it already: Sales History shows both, and the owner sorts it out.
      rethrow;
    }
  }

  List<Map<String, Object?>> _queued() =>
      [for (final l in (db.setting(_queueKey) as List<Object?>? ?? const [])) if (l is Map) l.cast<String, Object?>()];

  void _queue(List<Map<String, Object?>> list) =>
      db.setSetting(_queueKey, list.isEmpty ? null : list.sublist(list.length > 50 ? list.length - 50 : 0));

  /// The sale this till already saved for a payment (paid here, but the link to the cloud was lost), by its reference.
  ({String id, String number})? savedFor(OpenPayment p) {
    final r = db.select(
        "SELECT s.id, s.number FROM payment x JOIN sale s ON s.id = x.sale_id WHERE x.method = 'mobile_money' AND x.reference IN (?, ?) "
        'ORDER BY s.at DESC LIMIT 1',
        [p.txid.isEmpty ? p.ref : p.txid, p.ref]);
    return r.isEmpty ? null : (id: r.first['id']! as String, number: r.first['number']! as String);
  }

  /// One round: links kept from before go up, then the payments still to record are fetched; the ones this till has a
  /// sale for are linked to it. Returns the rest, for someone to record or mark handled. Throws [CloudOffline].
  Future<List<OpenPayment>> run() async {
    final queued = _queued();
    if (queued.isNotEmpty) {
      final left = <Map<String, Object?>>[];
      for (final l in queued) {
        try {
          await settle(RxposPayment('${l['provider']}', '${l['ref']}'), saleId: '${l['saleId']}', saleNumber: '${l['saleNumber']}');
        } on CloudOffline {
          left.add(l);
        } on PaymentTaken {
          // Taken by another sale meanwhile: nothing more to send.
        }
      }
      _queue(left);
    }
    final rest = <OpenPayment>[];
    for (final p in await open()) {
      final sale = savedFor(p);
      if (sale == null) {
        rest.add(p);
        continue;
      }
      try {
        await link(p.request, saleId: sale.id, saleNumber: sale.number);
      } on PaymentTaken {
        rest.add(p);
      }
    }
    return rest;
  }
}
