import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/alerts.dart';
import 'package:rxpos_pro/data/calendar.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/storage_log.dart';

// The alerts bell: what it finds, who sees what, and what counts as read or already announced.
void main() {
  late AppDatabase db;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 13, 9, 0);
  final today = dayOf(now);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: DateTime(2026, 10, 1));
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db, role: 'cashier');
  });
  tearDown(() => db.close());

  test('expired and expiring batches, a bad fridge reading and today\'s events become alerts, urgent first', () {
    final batch = db.select('SELECT b.id FROM batch b WHERE b.qty > 0 LIMIT 2');
    db.execute("UPDATE batch SET expiry = '2026-12-01' WHERE id = ?", [batch[0]['id']]);
    db.execute("UPDATE batch SET expiry = '2026-12-20' WHERE id = ?", [batch[1]['id']]);
    StorageLog(db).add(owner, place: 'fridge', tempTenths: 110, now: now.subtract(const Duration(hours: 1)));
    TeamCalendar(db).save(owner, title: 'NDA inspection', day: today, start: '10:00', now: now);
    final alerts = Alerts(db).today(owner, now: now, settings: settings);
    final kinds = [for (final a in alerts) a.kind];
    expect(kinds, containsAll(['expired', 'expiring', 'storage', 'calendar']));
    expect(alerts.first.level, AlertLevel.urgent);
    expect(alerts.firstWhere((a) => a.kind == 'calendar').title, 'Today: NDA inspection');
    expect(alerts.firstWhere((a) => a.kind == 'expired').page, 'stock.expiry');
    for (var i = 1; i < alerts.length; i++) {
      expect(alerts[i - 1].level.index, lessThanOrEqualTo(alerts[i].level.index));
    }
  });

  test('a cashier sees only what their role may open', () {
    final cashierKinds = {for (final a in Alerts(db).today(cashier, now: now, settings: settings)) a.kind};
    expect(cashierKinds.intersection({'slow'}), isEmpty);
    expect(cashier.can('reports'), isFalse);
  });

  test('opening the bell marks today\'s alerts read; a bigger alert is new again; tomorrow starts fresh', () {
    final alerts = Alerts(db);
    const a = Alert('low', AlertLevel.attention, '3 medicines low', 'Order them', 'stock.reorder', 3);
    alerts.markRead(today, [a]);
    expect(alerts.read(today), {'low:3'});
    const bigger = Alert('low', AlertLevel.attention, '4 medicines low', 'Order them', 'stock.reorder', 4);
    expect(alerts.read(today).contains(bigger.key), isFalse);
    expect(alerts.read('2026-12-14'), isEmpty);
    alerts.markAnnounced(today, a.key);
    alerts.markAnnounced(today, 'expired:1');
    expect(alerts.announced(today), {'low:3', 'expired:1'});
    expect(alerts.announced('2026-12-14'), isEmpty);
    expect((countWord(3), countWord(10), countWord(25)), ('3', '10+', '10+'));
  });

  test('the bell groups alerts by topic, the most pressing topic first', () {
    Alert a(String kind, AlertLevel l) => Alert(kind, l, kind, '', 'p', 1);
    final g = groupAlerts([a('refills', AlertLevel.info), a('low', AlertLevel.info), a('storage', AlertLevel.urgent), a('expiring', AlertLevel.attention),
      a('expired', AlertLevel.urgent), a('held', AlertLevel.info), a('hot', AlertLevel.info)]);
    expect(g.map((x) => x.$1), [AlertGroup.expiry, AlertGroup.coldChain, AlertGroup.stock, AlertGroup.refills, AlertGroup.today]);
    expect(g.first.$2.map((x) => x.kind), ['expired', 'expiring']);
    expect(g[1].$2.map((x) => x.kind), ['storage', 'hot']);
    expect(groupAlerts(const []), isEmpty);
  });
}
