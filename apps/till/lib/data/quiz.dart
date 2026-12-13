import 'dart:math';

import '../core/clock.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart' show Session, newId;

/// The drug quiz: 8 quick questions built from the pharmacy's own medicines, so it works without the internet, and a
/// team board for the month.

class QuizQuestion {
  const QuizQuestion(this.question, this.options, this.answer, this.explain);
  final String question;
  final List<String> options; // always 4
  final int answer; // index into options
  final String explain;
}

class QuizMedicine {
  const QuizMedicine(this.name, this.generic, this.form);
  final String name;
  final String generic;
  final String form;
}

class BoardRow {
  const BoardRow(this.userId, this.name, this.quizzes, this.score, this.total);
  final String userId;
  final String name;
  final int quizzes;
  final int score;
  final int total;
  int get percent => total == 0 ? 0 : (score * 100 / total).round();
}

class DrugQuiz {
  DrugQuiz(this.db);
  final AppDatabase db;

  static const length = 8;

  /// Medicines (never kits) with a generic name, those in stock when there are at least [length] of them, all of them otherwise.
  (List<QuizMedicine> base, List<QuizMedicine> all) medicines() {
    QuizMedicine of(Map<String, Object?> r) => QuizMedicine(r['name'] as String, (r['generic'] as String).trim(), (r['form'] as String).trim());
    final all = [for (final r in db.select('SELECT name, generic, form FROM product WHERE active = 1 AND is_kit = 0 ORDER BY name')) of(r)];
    final stocked = [
      for (final r in db.select('SELECT p.name, p.generic, p.form FROM product p WHERE p.active = 1 AND p.is_kit = 0 AND '
          '(SELECT coalesce(sum(qty), 0) FROM batch b WHERE b.product_id = p.id) > 0 ORDER BY p.name'))
        of(r)
    ];
    return (stocked.length >= length ? stocked : all, all);
  }

  /// A new quiz. Fewer than [length] questions when the list has too few medicines with generic names.
  List<QuizQuestion> make({Random? random}) {
    final rnd = random ?? Random();
    final (base, all) = medicines();
    return build(base, all, rnd);
  }

  static List<QuizQuestion> build(List<QuizMedicine> base, List<QuizMedicine> all, Random rnd) {
    List<T> shuffled<T>(Iterable<T> xs) => xs.toList()..shuffle(rnd);
    bool hasGeneric(QuizMedicine p) => p.generic.isNotEmpty && p.generic.toLowerCase() != p.name.toLowerCase();
    final pool = shuffled(base.where(hasGeneric)).take(length).toList();
    // One spelling for each, whatever the letters' case, so no two options read the same.
    final generics = {for (final p in all) if (p.generic.isNotEmpty) p.generic.toLowerCase(): p.generic}.values;
    final forms = {for (final p in all) if (p.form.isNotEmpty) p.form.toLowerCase(): p.form}.values;
    final out = <QuizQuestion>[];
    for (var i = 0; i < pool.length; i++) {
      final p = pool[i];
      final kind = i % 3;
      if (kind == 1 && p.form.isNotEmpty) {
        final others = shuffled(forms.where((f) => f.toLowerCase() != p.form.toLowerCase())).take(3).toList();
        if (others.length == 3) {
          final opts = shuffled([p.form, ...others]);
          out.add(QuizQuestion('What formulation is ${p.name}?', opts, opts.indexOf(p.form),
              '${p.name} is ${p.form.toLowerCase()} (${p.generic}).'));
          continue;
        }
      }
      if (kind == 2) {
        final brands = <String>[];
        for (final x in shuffled(base.where((x) => hasGeneric(x) && x.generic.toLowerCase() != p.generic.toLowerCase()))) {
          if (!brands.contains(x.name)) brands.add(x.name);
          if (brands.length == 3) break;
        }
        if (brands.length == 3) {
          final opts = shuffled([p.name, ...brands]);
          out.add(QuizQuestion('Which of these contains ${p.generic}?', opts, opts.indexOf(p.name), '${p.name} contains ${p.generic}.'));
          continue;
        }
      }
      final others = shuffled(generics.where((g) => g.toLowerCase() != p.generic.toLowerCase())).take(3).toList();
      if (others.length < 3) continue;
      final opts = shuffled([p.generic, ...others]);
      out.add(QuizQuestion('What is the generic name (active ingredient) of ${p.name}?', opts, opts.indexOf(p.generic),
          '${p.name} contains ${p.generic}.'));
    }
    return out;
  }

  /// Keeps a finished quiz for the team board.
  void save(Session session, {required int score, required int total, required DateTime now}) {
    if (total <= 0 || score < 0 || score > total) throw ArgumentError('A score must be between 0 and the number of questions.');
    final id = newId();
    db.transaction(() {
      db.execute('INSERT INTO quiz_result (id, user_id, score, total, source, at, day) VALUES (?,?,?,?,?,?,?)',
          [id, session.userId, score, total, 'offline', now.millisecondsSinceEpoch, dayOf(now)]);
      recordChange(db, now, session.tillCode, 'quiz_result', id, rowOf(db, 'quiz_result', id));
    });
  }

  /// This month's board: best percentage first, then most quizzes.
  List<BoardRow> board(String month) {
    final rows = [
      for (final r in db.select(
          'SELECT q.user_id, u.name, count(*) n, sum(q.score) s, sum(q.total) t FROM quiz_result q '
          'JOIN app_user u ON u.id = q.user_id WHERE substr(q.day, 1, 7) = ? GROUP BY q.user_id',
          [month]))
        BoardRow(r['user_id'] as String, r['name'] as String, r['n'] as int, r['s'] as int, r['t'] as int)
    ];
    rows.sort((a, b) {
      final pa = a.score * b.total, pb = b.score * a.total; // compares a.score/a.total with b.score/b.total exactly
      if (pa != pb) return pb - pa;
      if (a.quizzes != b.quizzes) return b.quizzes - a.quizzes;
      return a.name.compareTo(b.name);
    });
    return rows;
  }
}
