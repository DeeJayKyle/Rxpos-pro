import 'audit.dart';
import 'database.dart';
import 'sales.dart' show Session, newId;

/// An unfinished delivery, saved to finish later: RxPOS's Drafts tab of Purchase History. Stock does not move until the
/// delivery itself is saved. Drafts are kept in the setting `stock.delivery_drafts` on this computer.
class DeliveryDraft {
  const DeliveryDraft({
    required this.id,
    required this.startedAt,
    required this.userId,
    required this.userName,
    required this.data,
  });
  final String id;
  final DateTime startedAt;
  final String userId;
  final String userName;

  /// What was typed: supplierId, invoiceNo, invoiceDate, paid, paidWith, note, invoiceTotal, orderId, orderNumber, and
  /// lines (productId, name, packs, size, total, batch, expiry, price, ordered).
  final Map<String, Object?> data;

  List<Map<String, Object?>> get lines => [for (final l in (data['lines'] as List? ?? const [])) (l as Map).cast<String, Object?>()];
  int get total => lines.fold(0, (a, l) => a + (int.tryParse('${l['total'] ?? ''}'.replaceAll(',', '')) ?? 0));
  String get supplierId => data['supplierId'] as String? ?? '';
  String get invoiceNo => data['invoiceNo'] as String? ?? '';

  Map<String, Object?> toJson() => {'id': id, 'startedAt': startedAt.millisecondsSinceEpoch, 'userId': userId, 'userName': userName, 'data': data};
  static DeliveryDraft fromJson(Map<String, Object?> m) => DeliveryDraft(
        id: m['id']! as String,
        startedAt: DateTime.fromMillisecondsSinceEpoch(m['startedAt']! as int),
        userId: m['userId'] as String? ?? '',
        userName: m['userName'] as String? ?? '',
        data: (m['data'] as Map? ?? const {}).cast<String, Object?>(),
      );
}

class DeliveryDrafts {
  DeliveryDrafts(this.db);
  final AppDatabase db;

  List<DeliveryDraft> _all() => switch (db.setting('stock.delivery_drafts')) {
        final List<Object?> l => [for (final m in l) if (m is Map) DeliveryDraft.fromJson(m.cast<String, Object?>())],
        _ => [],
      };

  void _store(List<DeliveryDraft> l) => db.setSetting('stock.delivery_drafts', [for (final d in l) d.toJson()]);

  /// Drafts newest first: the person's own, or every draft for those who may see all (the money or settings right).
  List<DeliveryDraft> list(Session session) {
    final all = _all()..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return seesAll(session) ? all : [for (final d in all) if (d.userId == session.userId) d];
  }

  bool seesAll(Session session) => session.can('money') || session.can('settings');

  DeliveryDraft? byId(String id) => _all().where((d) => d.id == id).firstOrNull;

  /// Saves what was typed as a draft: a new one, or over the draft being continued ([id]). Returns its id.
  String save(Session session, Map<String, Object?> data, {String? id, DateTime? now}) {
    if (!session.can('receive')) throw ArgumentError('Your role may not receive deliveries');
    final t = now ?? DateTime.now();
    final all = _all();
    final was = id == null ? null : all.where((d) => d.id == id).firstOrNull;
    final draft = DeliveryDraft(
      id: was?.id ?? newId(),
      startedAt: was?.startedAt ?? t,
      userId: was?.userId ?? session.userId,
      userName: was?.userName ?? session.userName,
      data: data,
    );
    _store([for (final d in all) if (d.id != draft.id) d, draft]);
    if (was == null) {
      audit(db, userId: session.userId, action: 'delivery_draft', now: t,
          summary: 'Delivery draft saved: ${draft.lines.length} line${draft.lines.length == 1 ? '' : 's'}${draft.invoiceNo.isEmpty ? '' : ', invoice ${draft.invoiceNo}'}');
    }
    return draft.id;
  }

  /// Takes a draft away: done when its delivery is saved, or discarded (which goes in the audit log).
  void remove(Session session, String id, {bool discarded = false, DateTime? now}) {
    final all = _all();
    final d = all.where((x) => x.id == id).firstOrNull;
    if (d == null) return;
    if (discarded && d.userId != session.userId && !seesAll(session)) throw ArgumentError('Only its owner or a supervisor may discard it');
    _store([for (final x in all) if (x.id != id) x]);
    if (discarded) {
      audit(db, userId: session.userId, action: 'delivery_draft_discard', now: now,
          summary: 'Delivery draft discarded: ${d.lines.length} line${d.lines.length == 1 ? '' : 's'}, started by ${d.userName}');
    }
  }
}
