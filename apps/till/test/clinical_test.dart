import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clinical.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/clinical_check.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  const amox = SafetyItem('a', 'Amoxicillin 500 mg', 'amoxicillin');
  const amoxil = SafetyItem('b', 'Amoxil 500 mg', 'amoxicillin');
  const cef = SafetyItem('c', 'Cefalexin 250 mg', 'cefalexin');
  const ibu = SafetyItem('d', 'Ibuprofen 400 mg', 'ibuprofen');
  const dic = SafetyItem('e', 'Diclofenac 50 mg', 'diclofenac');
  const warf = SafetyItem('f', 'Warfarin 5 mg', 'warfarin');
  const tram = SafetyItem('g', 'Tramadol 50 mg', 'tramadol');
  const diaz = SafetyItem('h', 'Diazepam 5 mg', 'diazepam');
  const cipro = SafetyItem('i', 'Ciprofloxacin 500 mg', 'ciprofloxacin');
  const iron = SafetyItem('j', 'Ferrous sulphate 200 mg', 'ferrous sulphate');
  const metro = SafetyItem('k', 'Flagyl 400 mg', 'metronidazole');

  test('a penicillin allergy is major for penicillins and a caution for cephalosporins', () {
    final r = safetyCheck([amox, cef], customerName: 'Grace', allergies: 'Penicillin - rash');
    expect(r.level, SafetyLevel.major);
    expect(r.findings.first.text, 'Amoxicillin 500 mg: penicillin allergy recorded for Grace');
    expect(r.findings.any((f) => f.level == SafetyLevel.caution && f.text.contains('cephalosporins')), isTrue);
  });

  test('"none known" and a walk-in check no allergies', () {
    expect(safetyCheck([amox], customerName: 'Grace', allergies: 'None known').findings, isEmpty);
    final walkIn = safetyCheck([amox]);
    expect(walkIn.findings, isEmpty);
    expect(walkIn.allergiesKnown, isFalse);
  });

  test('a medicine named in the allergy note is caught when no class rule matched', () {
    final r = safetyCheck([metro], customerName: 'Grace', allergies: 'metronidazole (vomiting)');
    expect(r.findings.single.text, 'Flagyl 400 mg: "metronidazole" allergy recorded for Grace');
  });

  test('the same generic twice, or two NSAIDs, is a caution', () {
    expect(safetyCheck([amox, amoxil]).findings.single.text, 'Same medicine twice: Amoxicillin 500 mg and Amoxil 500 mg (amoxicillin)');
    expect(safetyCheck([ibu, dic]).findings.single.text, 'Two NSAIDs: Ibuprofen 400 mg and Diclofenac 50 mg');
  });

  test('interactions come major first', () {
    final r = safetyCheck([cipro, iron, warf, ibu]);
    expect(r.level, SafetyLevel.major);
    expect(r.findings.first.level, SafetyLevel.major);
    expect(r.findings.map((f) => f.text), contains('Warfarin 5 mg + Ibuprofen 400 mg: bleeding risk (anticoagulant with an NSAID or aspirin)'));
    expect(r.findings.last.level, SafetyLevel.caution);
    expect(safetyCheck([tram, diaz]).findings.single.text, contains('breathing can slow dangerously'));
  });

  test("the till reads generics and the client's recorded allergies", () {
    final now = DateTime(2026, 12, 13, 10);
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
    final id = Customers(db).save(owner, name: 'Grace Nansubuga', allergies: 'penicillin', now: now);
    final cat = Catalog(db);
    final hit = cat.search('Amoxicillin 500 mg', dayOf(now)).firstWhere((p) => p.name == 'Amoxicillin 500 mg');
    final cart = const Cart().add(hit, 1).copyWith(customer: Customer(id, 'Grace Nansubuga'));
    final r = checkSale(db, cart);
    expect(r.major, isTrue);
    expect(r.findings.first.text, contains('penicillin allergy recorded for Grace Nansubuga'));
    expect(checkSale(db, const Cart().add(hit, 1)).allergiesKnown, isFalse);
  });
}
