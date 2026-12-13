import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/directions.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/drug_info.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/print/label_pdf.dart';
import 'package:rxpos_pro/print/receipt.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  late AppDatabase db;
  late Session owner;
  final now = DateTime(2026, 12, 13, 10);
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  ProductHit hit(String name) => Catalog(db).search(name, today).firstWhere((p) => p.name == name);
  SavedSale pay(Cart c) => Sales(db).complete(
      cart: c, tender: Tender(c.clientDue, [PaymentPart(PayMethod.cash, c.clientDue)]), session: owner, settings: const Settings(), now: now);

  const amox = Directions(dose: '1 capsule', often: '3 times a day', days: 5, patient: 'Grace', warnings: ['full_course', 'after_meals']);

  group('directions', () {
    test('read as one sentence, warnings in a fixed order, and round-trip', () {
      expect(amox.line, 'Take 1 capsule 3 times a day for 5 days.');
      expect(amox.warningTexts, ['Take after meals', 'Complete the full course']);
      expect(Directions.fromJson(jsonDecode(jsonEncode(amox.toJson())) as Map<String, Object?>), amox);
      expect(const Directions(days: 1).line, 'Take for 1 day.');
      expect(const Directions(patient: 'Grace').isEmpty, isTrue);
    });

    test('are tidied and checked; empty ones are dropped', () {
      final (d, problem) = const Directions(dose: '  2   tablets ', often: 'twice a day', warnings: ['shake', 'nonsense']).tidy();
      expect(problem, isNull);
      expect(d!.dose, '2 tablets');
      expect(d.warnings, ['shake']);
      expect(const Directions(days: 400).tidy().$2, 'Days must be from 1 to 365');
      expect(const Directions(patient: 'Grace').tidy(), (null, null));
      expect(Directions(note: 'x' * 201).tidy().$2, 'Keep the note to 200 characters');
    });

    test('stay on the line through more of it, a held sale and a pack change; kits take none', () {
      var c = const Cart().add(hit('Amoxicillin 500 mg'), 1).setDirections(0, amox);
      c = c.add(hit('Amoxicillin 500 mg'), 1);
      expect(c.lines.single.qty, 2);
      expect(c.lines.single.directions, amox);
      final back = Cart.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, Object?>);
      expect(back.lines.single.directions, amox);
      expect(c.setDirections(0, null).lines.single.directions, isNull);
      expect(c.setDirections(5, amox), same(c));
    });

    test('are saved with the sale, print under the line on the receipt, and are never changed', () {
      final c = const Cart().add(hit('Amoxicillin 500 mg'), 1).setDirections(0, amox).add(hit('ORS sachet'), 2);
      final s = pay(c);
      expect(db.select('SELECT COUNT(*) AS n FROM sale_line_directions').first['n'], 1);
      final r = ReceiptData.load(db, s.id)!;
      expect(r.lines.first.directions, amox);
      expect(r.lines.last.directions, isNull);
      final text = plainText(layoutReceipt(r, const ReceiptStyle()), 48);
      expect(text, contains('Take 1 capsule 3 times a day for 5 days.'));
      expect(text, contains('Complete the full course'));
      expect(text, contains('For Grace'));
      expect(text.indexOf('Take 1 capsule'), lessThan(text.indexOf('ORS sachet')));
      expect(ReceiptData.fromJson(jsonDecode(jsonEncode(r.toJson())) as Map<String, Object?>).lines.first.directions, amox);
      expect(() => db.execute("UPDATE sale_line_directions SET dose = '2 capsules'"), throwsA(anything));
      expect(() => db.execute('DELETE FROM sale_line_directions'), throwsA(anything));
    });

    test('a bad dose stops the sale with the medicine named', () {
      final c = const Cart().add(hit('Amoxicillin 500 mg'), 1).setDirections(0, Directions(dose: 'x' * 61));
      expect(() => pay(c), throwsA(isA<SaleRefused>().having((e) => e.message, 'message', 'Amoxicillin 500 mg: Keep the dose to 60 characters')));
      expect(db.select('SELECT COUNT(*) AS n FROM sale').first['n'], 0);
    });

    test('make a label', () async {
      final l = LabelInfo(pharmacy: 'Sample Pharmacy', phone: '0700 000000', medicine: 'Amoxicillin 500 mg', qty: 2, unit: 'strip',
          directions: amox, date: now);
      expect(labelLines(l), [
        'Sample Pharmacy · 0700 000000',
        'Amoxicillin 500 mg × 2 strip',
        'Take 1 capsule 3 times a day for 5 days.',
        'Take after meals',
        'Complete the full course',
        'Patient: Grace',
        'Date: 13/12/2026',
      ]);
      final pdf = await labelPdf([l, l]);
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    });
  });

  group('other names', () {
    test('are tidied when saved and found by the till', () {
      final p = Medicines(db).list(query: 'Paracetamol').first;
      expect(p.aliases, ['Panadol', 'Acetaminophen']);
      expect(Catalog(db).search('panadol', today).first.name, 'Paracetamol 500 mg');
      expect(Catalog(db).search('coartem', today).first.name, 'Artemether/Lumefantrine 20/120 mg');
      final id = Medicines(db).save(owner, const ProductInput(name: 'Loratadine 10 mg', form: 'Tablets', retailPrice: 2000,
          aliases: ['Zyrtec, zyrtec;  Allergy   tabs', 'loratadine 10 mg', '']), now: now);
      expect(Medicines(db).byId(id)!.aliases, ['Zyrtec', 'Allergy tabs']);
      expect(Catalog(db).search('zyrtec', today).first.name, 'Loratadine 10 mg');
      expect(Medicines(db).list(query: 'allergy').single.id, id);
      // a changed name list is searched at once; the old name is no longer found
      Medicines(db).save(owner, ProductInput.from(Medicines(db).byId(id)!).withAliases(['Reactine']), now: now);
      expect(Catalog(db).search('zyrtec', today), isEmpty);
      expect(Catalog(db).search('reactine', today).first.id, id);
    });

    test('tidyAliases drops repeats and the medicine\'s own name', () {
      expect(tidyAliases(['Panadol', 'PANADOL', 'Paracetamol 500 mg', ' Calpol ; '], 'Paracetamol 500 mg'), 'Panadol; Calpol');
      expect(splitAliases(' a ;; b '), ['a', 'b']);
    });
  });

  group('drug information', () {
    String label(String generic) => jsonEncode({
          'results': [
            {
              'openfda': {'generic_name': [generic.toUpperCase()], 'brand_name': ['BRAND']},
              'indications_and_usage': ['1 INDICATIONS AND USAGE Treats infections caused by bacteria.'],
              'dosage_and_administration': ['Take one capsule three times a day.'],
              'adverse_reactions': ['Diarrhoea, rash.'],
              'drug_interactions': ['Warfarin.'],
            },
          ],
        });

    test('the words tried: generic first, then the name without strength and form', () {
      expect(DrugInfo.terms(generic: 'amoxicillin', name: 'Amoxil 500 mg Capsules'), ['amoxicillin', 'amoxil']);
      expect(DrugInfo.terms(name: 'Amoxicillin 250 mg/5 ml'), ['amoxicillin']);
      expect(DrugInfo.terms(typed: 'xy'), isEmpty);
      expect(DrugInfo.uriFor('amoxicillin').host, 'api.fda.gov');
    });

    test('a label found is kept for 30 days and shown without asking again', () async {
      var calls = 0;
      Future<String?> fetch(Uri u) async {
        calls++;
        return label('amoxicillin');
      }

      final info = DrugInfo(db, fetch: fetch);
      final r = await info.look(['amoxicillin'], now: now);
      expect(r.state, DrugInfoState.found);
      expect(r.label!.title, 'Amoxicillin');
      expect(r.label!.sections['uses'], 'Treats infections caused by bacteria.');
      expect(r.label!.sections['side_effects'], 'Diarrhoea, rash.');
      expect((await info.look(['amoxicillin'], now: now.add(const Duration(days: 29)))).state, DrugInfoState.found);
      expect(calls, 1);
      await info.look(['amoxicillin'], now: now.add(const Duration(days: 31)));
      expect(calls, 2);
    });

    test('not found is remembered for a day, then the next words are tried', () async {
      final asked = <String>[];
      Future<String?> fetch(Uri u) async {
        final term = u.queryParameters['search']!;
        asked.add(term);
        return term.contains('amoxil') ? label('amoxicillin') : null;
      }

      final info = DrugInfo(db, fetch: fetch);
      expect((await info.look(['zzzcillin', 'amoxil'], now: now)).state, DrugInfoState.found);
      expect(asked.length, 2);
      expect((await info.look(['zzzcillin'], now: now.add(const Duration(hours: 5)))).state, DrugInfoState.notFound);
      expect(asked.length, 2);
      await info.look(['zzzcillin'], now: now.add(const Duration(days: 2)));
      expect(asked.length, 3);
    });

    test('offline shows the saved copy, marked as not refreshed, or says it has none', () async {
      final ok = DrugInfo(db, fetch: (_) async => label('metformin'));
      await ok.look(['metformin'], now: now);
      final off = DrugInfo(db, fetch: (_) async => throw const DrugInfoOffline('no network'));
      final stale = await off.look(['metformin'], now: now.add(const Duration(days: 40)));
      expect(stale.state, DrugInfoState.found);
      expect(stale.stale, isTrue);
      expect((await off.look(['ibuprofen'], now: now)).state, DrugInfoState.offline);
      final broken = DrugInfo(db, fetch: (_) async => throw Exception('500'));
      expect((await broken.look(['ibuprofen'], now: now)).state, DrugInfoState.failed);
    });
  });
}
