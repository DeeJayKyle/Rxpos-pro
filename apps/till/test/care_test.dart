import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/calendar.dart';
import 'package:rxpos_pro/data/care.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/data/storage_log.dart';
import 'package:rxpos_pro/data/weather.dart';
import 'package:rxpos_pro/state/cart.dart';

// Refill and balance reminders, the cold-chain log and the team calendar.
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

  ProductHit find(String name, String day) => Catalog(db).search(name, day).firstWhere((p) => p.name == name);
  SavedSale sell(Cart cart, DateTime at, [PayMethod method = PayMethod.cash]) => Sales(db).complete(
      cart: cart, tender: Tender(cart.figures.total, [PaymentPart(method, cart.figures.total, reference: 'TX1001')]), session: owner, settings: settings, now: at);
  void repeatEvery(String name, int days) {
    final p = Medicines(db).list(query: name).firstWhere((m) => m.name == name);
    final input = ProductInput.from(p);
    Medicines(db).save(owner, ProductInput(
        id: input.id, name: input.name, generic: input.generic, form: input.form, pack: input.pack, unit: input.unit,
        barcode: input.barcode, retailPrice: input.retailPrice, wholesalePrice: input.wholesalePrice, vatRateBp: input.vatRateBp,
        reorderLevel: input.reorderLevel, shelf: input.shelf, category: input.category, rxOnly: input.rxOnly,
        controlled: input.controlled, active: input.active, loose: input.loose, sellAs: input.sellAs, aliases: input.aliases,
        packs: packsOf(db, [p.id])[p.id] ?? const [], refillDays: days), now: now);
  }

  group('templates and phones', () {
    test('placeholders fill in, unknown ones stay, and the SMS count follows the length', () {
      expect(fillTemplate('Hi {name}, {pharmacy} {Amount} {other}', {'name': 'Grace', 'pharmacy': 'Kampala Pharmacy', 'amount': '5,000'}),
          'Hi Grace, Kampala Pharmacy 5,000 {other}');
      expect(firstName('  Grace   Nansubuga '), 'Grace');
      expect((smsParts(''), smsParts('a' * 160), smsParts('a' * 161), smsParts('a' * 307)), (0, 1, 2, 3));
    });

    test('Ugandan numbers in any usual form become one international number; short ones are refused', () {
      for (final raw in ['0772 100 200', '+256 772100200', '772100200', '00256772100200', '256-772-100-200']) {
        expect(normalisePhone(raw), '256772100200', reason: raw);
      }
      expect((normalisePhone(''), normalisePhone('0772'), normalisePhone('12+34')), (null, null, null));
      expect(whatsAppLink('256772100200', 'Hello there').toString(), 'https://wa.me/256772100200?text=Hello+there');
    });
  });

  group('reminders', () {
    test('a repeat medicine bought by a registered customer falls due after its days; voids and full returns do not count', () {
      repeatEvery('Metformin 500 mg', 30);
      final grace = Customers(db).save(owner, name: 'Grace Nansubuga', phone: '0772100200', now: now);
      final paul = Customers(db).save(owner, name: 'Paul Okello', phone: '0701000222', now: now);
      // Grace bought it 32 days ago: due 2 days ago. An older purchase is ignored in favour of the latest.
      sell(const Cart().add(find('Metformin 500 mg', '2026-10-15'), 30).copyWith(customer: Customer(grace, 'Grace Nansubuga')),
          DateTime(2026, 10, 15, 10));
      sell(const Cart().add(find('Metformin 500 mg', '2026-11-11'), 30).copyWith(customer: Customer(grace, 'Grace Nansubuga')),
          DateTime(2026, 11, 11, 10));
      // Paul bought it and returned all of it: nothing due.
      final paulSale = sell(const Cart().add(find('Metformin 500 mg', '2026-11-20'), 10).copyWith(customer: Customer(paul, 'Paul Okello')),
          DateTime(2026, 11, 20, 10));
      final line = SaleForReturn.load(db, paulSale.id)!.lines.single;
      Returns(db).save(saleId: paulSale.id, qty: {line.saleLineId: 10}, reason: 'Wrong medicine or strength', session: owner, settings: settings,
          now: DateTime(2026, 11, 20, 11));
      // A walk-in sale has nobody to remind.
      sell(const Cart().add(find('Metformin 500 mg', '2026-11-12'), 5), DateTime(2026, 11, 12, 10));

      final due = Reminders(db).refillsDue(today);
      expect(due.length, 1);
      final r = due.single;
      expect((r.customer, r.medicine, r.boughtOn, r.due, r.daysLate, r.fromPrescription), ('Grace Nansubuga', 'Metformin 500 mg', '2026-11-11', '2026-12-11', 2, false));
      expect(Reminders(db).refillMessage(r, pharmacy: 'Kampala Pharmacy'), contains('Hello Grace, this is Kampala Pharmacy. Your Metformin 500 mg is due for a refill on 11 Dec'));
      // Too far ahead or too long overdue drops off the list.
      expect(Reminders(db).refillsDue('2026-12-01'), isEmpty, reason: 'due in 10 days is past the 7-day window');
      expect(Reminders(db).refillsDue('2026-12-01', aheadDays: 10), hasLength(1));
      expect(Reminders(db).refillsDue('2027-01-10'), hasLength(1));
      expect(Reminders(db).refillsDue('2027-01-11'), isEmpty, reason: 'more than 30 days overdue');
    });

    test('a prescription with a refill interval counts, even for a medicine that is not a repeat medicine', () {
      final grace = Customers(db).save(owner, name: 'Grace Nansubuga', phone: '0772100200', now: now);
      final sale = sell(const Cart().add(find('Amoxicillin 500 mg', '2026-12-01'), 15).copyWith(customer: Customer(grace, 'Grace Nansubuga')),
          DateTime(2026, 12, 1, 10));
      Prescriptions(db).add(owner, saleId: sale.id, patient: 'Grace Nansubuga', prescriber: 'Dr Mukasa', issuedOn: '2026-12-01',
          refillDays: 14, now: DateTime(2026, 12, 1, 10, 5));
      expect(() => Prescriptions(db).add(owner, saleId: sale.id, patient: 'x y', prescriber: 'Dr y', issuedOn: '2026-12-01', refillDays: 0),
          throwsA(isA<BackOfficeRefused>()));
      final r = Reminders(db).refillsDue(today).single;
      expect((r.medicine, r.due, r.daysLate, r.fromPrescription), ('Amoxicillin 500 mg', '2026-12-15', -2, true));
    });

    test('debtors are listed largest first, the message carries the balance, and a reminder is recorded and audited', () {
      final grace = Customers(db).save(owner, name: 'Grace Nansubuga', phone: '0772100200', creditLimit: 500000, now: now);
      final paul = Customers(db).save(owner, name: 'Paul Okello', phone: '0701000222', creditLimit: 500000, now: now);
      final small = const Cart().add(find('Paracetamol 500 mg', today), 3).copyWith(customer: Customer(grace, 'Grace Nansubuga'));
      final big = const Cart().add(find('Paracetamol 500 mg', today), 12).copyWith(customer: Customer(paul, 'Paul Okello'));
      sell(small, now, PayMethod.credit);
      sell(big, now, PayMethod.credit);
      final list = Reminders(db).debtors();
      expect(list.map((d) => (d.name, d.owed)), [('Paul Okello', big.figures.total), ('Grace Nansubuga', small.figures.total)]);
      String grouped(int n) => n.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
      expect(Reminders(db).debtMessage(list.first, pharmacy: 'Kampala Pharmacy'),
          contains('your balance with us is UGX ${grouped(big.figures.total)}'));
      ReminderTexts.save(db, refill: '', debt: '{name}: {amount} please');
      expect(Reminders(db).debtMessage(list.first, pharmacy: 'x'), 'Paul: ${grouped(big.figures.total)} please');
      expect(ReminderTexts.read(db).refill, defaultRefillText, reason: 'an empty template goes back to the standard text');

      Reminders(db).record(owner, customerId: paul, kind: 'debt', channel: 'whatsapp', now: now);
      expect(Reminders(db).debtors().first.lastReminded, now);
      expect(db.select("SELECT summary FROM audit_log WHERE action = 'reminder.sent'").single['summary'],
          'Balance reminder to Paul Okello by WhatsApp');
      expect(() => db.execute('DELETE FROM customer_reminder'), throwsA(anything), reason: 'reminders are kept');
      expect(() => Reminders(db).record(owner, customerId: paul, kind: 'birthday', channel: 'sms', now: now), throwsArgumentError);
    });
  });

  group('cold chain', () {
    test('readings are judged against the safe ranges, out-of-range ones are audited, and a strike needs a reason', () {
      final log = StorageLog(db);
      expect((parseTenths('4.5'), parseTenths('4,5'), parseTenths('-1'), parseTenths('warm')), (45, 45, -10, null));
      expect((tenths(45), tenths(250), tenths(-15)), ('4.5', '25', '-1.5'));
      final ok = log.add(cashier, place: 'fridge', tempTenths: 52, now: now);
      final cold = log.add(cashier, place: 'fridge', tempTenths: 12, now: now.add(const Duration(hours: 6)));
      final humid = log.add(cashier, place: 'room', tempTenths: 230, humidity: 80, now: now);
      final outside = log.add(cashier, place: 'outside', tempTenths: 340, now: now);
      expect((ok.inRange, cold.inRange, humid.inRange, outside.inRange), (true, false, false, true));
      expect(cold.safeRange, '2 to 8 °C');
      expect(db.select("SELECT COUNT(*) AS n FROM audit_log WHERE action = 'storage.out_of_range'").first['n'], 2);
      expect(log.latest()['fridge']!.tempTenths, 12);
      expect(log.lastOutOfRange(), isTrue);
      expect(() => log.add(cashier, place: 'freezer', tempTenths: 10, now: now), throwsArgumentError);
      expect(() => log.add(cashier, place: 'room', tempTenths: 900, now: now), throwsStateError);

      expect(() => log.strike(cashier, cold.id, why: 'Typed wrong', now: now), throwsStateError, reason: 'a cashier may not strike one out');
      expect(() => log.strike(owner, cold.id, why: ' ', now: now), throwsStateError);
      log.strike(owner, cold.id, why: 'Typed 1.2 for 7.2', now: now);
      expect(log.latest()['fridge']!.tempTenths, 52, reason: 'a struck reading no longer counts as the last');
      expect(log.list(from: today, to: today).firstWhere((r) => r.id == cold.id).struckWhy, 'Typed 1.2 for 7.2');
      expect(() => log.strike(owner, cold.id, why: 'again', now: now), throwsStateError);
      expect(() => db.execute('UPDATE storage_reading SET temp_tenths = 60 WHERE id = ?', [ok.id]), throwsA(anything));
      expect(() => db.execute('DELETE FROM storage_reading'), throwsA(anything));
      expect(log.trend('fridge').map((r) => r.tempTenths), [52]);
      expect(log.csv(log.list(from: today, to: today)).split('\n').first, 'Time,Place,Temperature C,Humidity %,In range,Recorded by,Note,Struck out');
    });

    test('limits are set by the administrator and nonsense limits are refused', () {
      const StorageLimits(fridgeMin: 30, fridgeMax: 70, roomMax: 270).save(db);
      final l = StorageLimits.read(db);
      expect((l.inRange('fridge', 25, null), l.inRange('room', 265, null), l.inRange('store', 160, null)), (false, true, false));
      expect(() => const StorageLimits(fridgeMin: 80, fridgeMax: 20).save(db), throwsStateError);
    });
  });

  group('calendar', () {
    test('repeats land on the right days, a month-end event moves to the last day, and deleted events go', () {
      final cal = TeamCalendar(db);
      final staff = cal.save(owner, title: 'Staff meeting', day: '2026-12-07', start: '08:00', end: '09:00', repeat: 'weekly', now: now);
      cal.save(owner, title: 'Pay rent', day: '2026-10-31', repeat: 'monthly', now: now);
      cal.save(owner, title: 'Stock count', day: '2026-12-20', now: now);
      final items = cal.items(from: '2026-12-01', to: '2027-02-28', refills: false, expiries: false);
      expect(items.where((i) => i.title == 'Staff meeting').map((i) => i.day).take(3), ['2026-12-07', '2026-12-14', '2026-12-21']);
      expect(items.where((i) => i.title == 'Pay rent').map((i) => i.day), ['2026-12-31', '2027-01-31', '2027-02-28']);
      expect(items.where((i) => i.title == 'Stock count').single.allDay, isTrue);

      expect(() => cal.save(owner, title: ' ', day: '2026-12-01', now: now), throwsStateError);
      expect(() => cal.save(owner, title: 'x', day: '2026-12-01', start: '9am', now: now), throwsStateError);
      expect(() => cal.save(owner, title: 'x', day: '2026-12-01', start: '10:00', end: '09:00', now: now), throwsStateError);
      expect(() => cal.save(owner, title: 'x', day: '2026-12-10', repeat: 'daily', until: '2026-12-01', now: now), throwsStateError);

      cal.save(owner, id: staff, title: 'Staff meeting', day: '2026-12-07', start: '08:00', repeat: 'weekly', until: '2026-12-14', now: now);
      expect(cal.items(from: '2026-12-01', to: '2026-12-31', refills: false, expiries: false).where((i) => i.title == 'Staff meeting').length, 2);
      cal.delete(owner, staff, now: now);
      expect(cal.events().map((e) => e.title), ['Pay rent', 'Stock count']);
      expect(db.select("SELECT COUNT(*) AS n FROM audit_log WHERE action LIKE 'calendar.%'").first['n'], 5);
    });

    test('refills and expiries join the events, and the .ics and Google links are well formed', () {
      final cal = TeamCalendar(db);
      cal.save(owner, title: 'Inspection', day: '2026-12-16', start: '10:00', now: now);
      repeatEvery('Metformin 500 mg', 30);
      final grace = Customers(db).save(owner, name: 'Grace Nansubuga', now: now);
      sell(const Cart().add(find('Metformin 500 mg', '2026-11-16'), 30).copyWith(customer: Customer(grace, 'Grace Nansubuga')),
          DateTime(2026, 11, 16, 10));
      final items = cal.items(from: '2026-12-14', to: '2027-12-31', today: today);
      expect(items.where((i) => i.kind == CalendarKind.refill).single.day, '2026-12-16');
      final batch = db.select('SELECT expiry FROM batch WHERE qty > 0 AND expiry BETWEEN ? AND ? ORDER BY expiry LIMIT 1', ['2026-12-14', '2027-12-31']);
      if (batch.isNotEmpty) expect(items.any((i) => i.kind == CalendarKind.expiry && i.day == batch.first['expiry']), isTrue);
      final dec16 = items.where((i) => i.day == '2026-12-16').toList();
      expect(dec16.first.kind, CalendarKind.refill, reason: 'all-day items come before timed ones');

      final ics = cal.ics(dec16, pharmacy: 'Kampala, Pharmacy', now: now);
      expect(ics, startsWith('BEGIN:VCALENDAR\r\n'));
      expect(ics, contains('X-WR-CALNAME:Kampala\\, Pharmacy'));
      expect(ics, contains('DTSTART;VALUE=DATE:20261216\r\nDTEND;VALUE=DATE:20261217'));
      expect(ics, contains('DTSTART:20261216T100000\r\nDTEND:20261216T110000'));
      expect('BEGIN:VEVENT'.allMatches(ics).length, dec16.length);
      final g = cal.googleLink(dec16.last);
      expect((g.host, g.queryParameters['action'], g.queryParameters['dates']), ('calendar.google.com', 'TEMPLATE', '20261216T100000/20261216T110000'));
    });

    test('yearly on 29 February falls on 28 February in other years, and daily stops at its last day', () {
      const leap = CalendarEvent(id: 'a', title: 'Leap', day: '2028-02-29', repeat: 'yearly');
      expect(occurrences(leap, DateTime(2028), DateTime(2030, 12, 31)).map(dayOf), ['2028-02-29', '2029-02-28', '2030-02-28']);
      const daily = CalendarEvent(id: 'b', title: 'Daily', day: '2026-12-01', repeat: 'daily', until: '2026-12-03');
      expect(occurrences(daily, DateTime(2026, 11, 1), DateTime(2026, 12, 31)).map(dayOf), ['2026-12-01', '2026-12-02', '2026-12-03']);
      expect(occurrences(daily, DateTime(2026, 12, 2), DateTime(2026, 12, 2)).map(dayOf), ['2026-12-02']);
    });
  });

  group('weather', () {
    const body = '{"current":{"temperature_2m":31.2,"relative_humidity_2m":70,"apparent_temperature":34.0,"weather_code":95,'
        '"wind_speed_10m":9.5},"daily":{"temperature_2m_max":[32.0,29.0],"temperature_2m_min":[19.5,19.0],'
        '"precipitation_probability_max":[20,75]}}';

    test('a forecast is read, turned into advice, and logged once per branch every six hours', () async {
      Uri? asked;
      final w = Weather(db, fetch: (u) async {
        asked = u;
        return body;
      });
      final now0 = await w.now(WeatherPlace.read(db));
      expect(asked!.queryParameters['latitude'], '0.3476', reason: 'Kampala until a place is chosen');
      expect((now0.temp, now0.humidity, now0.condition, now0.rainToday, now0.rainTomorrow), (31.2, 70, 'Thunderstorm', 20, 75));
      final advice = now0.advice(const StorageLimits());
      expect(advice.length, 3);
      expect(advice[0], startsWith('Hot:'));
      expect(advice[1], startsWith('Humid:'));
      expect(advice[2], 'Rain likely tomorrow (75%).');
      expect(weatherSlot(DateTime(2026, 12, 13, 11, 59)), '2026-12-13T06');
      expect(w.log(owner.branchId, now0, DateTime(2026, 12, 13, 7)), isTrue);
      expect(w.log(owner.branchId, now0, DateTime(2026, 12, 13, 11)), isFalse, reason: 'same six hours');
      expect(w.log(owner.branchId, now0, DateTime(2026, 12, 13, 12)), isTrue);
      expect(() => WeatherNow.parse('x', '{"error":true}'), throwsFormatException);
    });

    test('the place can be searched and saved', () async {
      final w = Weather(db, fetch: (u) async => u.host.startsWith('geocoding')
          ? '{"results":[{"name":"Mbarara","admin1":"Western Region","country":"Uganda","latitude":-0.6072,"longitude":30.6545}]}'
          : body);
      final found = await w.search('Mbarara');
      expect(found.single.name, 'Mbarara, Western Region, Uganda');
      found.single.save(db);
      expect(WeatherPlace.read(db), found.single);
      expect(await w.search('M'), isEmpty);
    });
  });
}
