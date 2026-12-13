import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/crash_log.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/help.dart';
import 'package:rxpos_pro/data/quiz.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/ui/widgets/problem_note.dart';

// Get help (questions, support details, problem reports) and the drug quiz.
void main() {
  late AppDatabase db;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 13, 9, 0);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: DateTime(2026, 10, 1));
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db, role: 'cashier');
  });
  tearDown(() => db.close());

  test('every question can be found by words in it, and every word must match', () {
    expect(searchFaq(''), faqs);
    for (final f in faqs) {
      expect(searchFaq(f.question).first.id, f.id, reason: f.question);
    }
    expect(searchFaq('drawer printer').map((f) => f.id), contains('drawer'));
    expect(searchFaq('drawer zzzz'), isEmpty);
    expect(searchFaq('a'), faqs, reason: 'one letter is not a word to search on');
    // A word in the question ranks above the same word only in an answer.
    expect(searchFaq('receipt').first.id, 'receipt');
  });

  test('support details are checked and kept', () {
    expect(SupportDetails.read(db).isEmpty, isTrue);
    expect(SupportDetails.save(db, const SupportDetails(phone: '0772')), isNotNull);
    expect(SupportDetails.save(db, const SupportDetails(email: 'not an email')), isNotNull);
    expect(SupportDetails.save(db, const SupportDetails(phone: '0772 123456', email: 'help@example.com', hours: '8 to 8', remoteHelp: false)), isNull);
    final d = SupportDetails.read(db);
    expect((d.phone, d.email, d.hours, d.remoteHelp), ('0772 123456', 'help@example.com', '8 to 8', false));
    expect(intlPhone('0772 123456'), '256772123456');
    expect(intlPhone('+256 772 123456'), '256772123456');
    expect(supportMessage(pharmacy: 'Kampala Pharmacy', user: 'Grace', version: '3.0'),
        'Hello support, this is Grace at Kampala Pharmacy (RxPos Pro 3.0).');
  });

  test('problem reports are scrubbed, kept once a day, and only the newest 20 wait', () {
    final log = CrashLog(db);
    expect(CrashLog.scrub('Call 0772 123 456 or mail grace@pharmacy.ug about receipt 12345678'),
        'Call [number] or mail [email] about receipt [number]');
    expect(log.record(StateError('Bad state at 0772123456'), StackTrace.current, now: now), isTrue);
    expect(log.record(StateError('Bad state at 0772123456'), null, now: now), isFalse, reason: 'same error, same day');
    expect(log.record(StateError('Bad state at 0772123456'), null, now: now.add(const Duration(days: 1))), isTrue);
    expect(log.record('ResizeObserver loop limit exceeded', null, now: now), isFalse);
    final first = log.list().last;
    expect(first.message, 'Bad state: Bad state at [number]');
    expect(first.where, contains('help_quiz_test.dart'));
    log.sendByHand('The printer stopped. Call me on 0700 111222', now: now);
    log.sendByHand('The printer stopped. Call me on 0700 111222', now: now);
    expect(log.list().where((r) => r.kind == 'sent_by_hand'), hasLength(2), reason: 'a report sent by hand is never a repeat');
    expect(log.list().firstWhere((r) => r.kind == 'sent_by_hand').note, 'The printer stopped. Call me on [number]');
    for (var i = 0; i < 30; i++) {
      log.record('Error number $i', null, now: now.add(Duration(days: 2, minutes: i)));
    }
    expect(log.waiting, CrashLog.keep);
    expect(log.list().first.message, 'Error number 29');
  });

  test('a problem nothing caught is told in plain words', () {
    expect(problemWords(const FileSystemException('Cannot open file', r'C:\Users\Grace\Documents\RxPos Pro\Sales lines.csv')),
        'Could not save Sales lines.csv. If it is open in Excel or another program, close it and try again.');
    expect(problemWords(const SocketException('Failed host lookup')), startsWith('The internet did not answer'));
    expect(problemWords(StateError('x')), contains('Get help'));
  });

  test('a quiz has up to 8 questions, each with 4 different options and the right one among them', () {
    final qs = DrugQuiz(db).make(random: Random(7));
    expect(qs.length, greaterThanOrEqualTo(4));
    expect(qs.length, lessThanOrEqualTo(DrugQuiz.length));
    for (final q in qs) {
      expect(q.options, hasLength(4));
      expect(q.options.map((o) => o.toLowerCase()).toSet(), hasLength(4), reason: q.question);
      expect(q.answer, inInclusiveRange(0, 3));
    }
    // Every answer is true of the pharmacy's own medicines.
    final meds = {for (final r in db.select('SELECT name, generic, form FROM product')) r['name'] as String: r};
    for (final q in qs) {
      final right = q.options[q.answer];
      if (q.question.startsWith('What is the generic name')) {
        final name = q.question.substring('What is the generic name (active ingredient) of '.length, q.question.length - 1);
        expect(meds[name]!['generic'], right);
      } else if (q.question.startsWith('What formulation')) {
        final name = q.question.substring('What formulation is '.length, q.question.length - 1);
        expect(meds[name]!['form'], right);
      } else {
        final generic = q.question.substring('Which of these contains '.length, q.question.length - 1);
        expect(meds[right]!['generic'], generic);
      }
    }
  });

  test('too few medicines with generic names make no quiz', () {
    final qs = DrugQuiz.build([const QuizMedicine('Panadol', 'Paracetamol', 'Tablets')], const [], Random(1));
    expect(qs, isEmpty);
  });

  test('results go on the month\'s board, best percentage first, and are recorded for sync', () {
    final quiz = DrugQuiz(db);
    quiz.save(cashier, score: 6, total: 8, now: now);
    quiz.save(owner, score: 8, total: 8, now: now);
    quiz.save(cashier, score: 8, total: 8, now: now);
    quiz.save(owner, score: 5, total: 8, now: DateTime(2026, 11, 30));
    expect(() => quiz.save(owner, score: 9, total: 8, now: now), throwsArgumentError);
    final board = quiz.board('2026-12');
    expect(board.map((b) => (b.userId, b.quizzes, b.percent)).toList(), [(owner.userId, 1, 100), (cashier.userId, 2, 88)]);
    expect(db.select("SELECT count(*) n FROM change_record WHERE entity = 'quiz_result'").first['n'], 4);
    expect(() => db.execute('DELETE FROM quiz_result'), throwsA(anything));
  });
}
