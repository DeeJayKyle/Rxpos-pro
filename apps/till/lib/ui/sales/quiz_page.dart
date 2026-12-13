import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../data/quiz.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page_frame.dart';

/// For tests: the same quiz every time.
final quizRandomProvider = Provider<Random?>((ref) => null);

/// Team > Drug quiz: eight questions on the pharmacy's own medicines, an answer and its reason after each, and the
/// team board for this month.
class QuizPage extends ConsumerStatefulWidget {
  const QuizPage({super.key});
  @override
  ConsumerState<QuizPage> createState() => _QuizPageState();
}

class _QuizPageState extends ConsumerState<QuizPage> {
  List<QuizQuestion>? _questions;
  final _picked = <int?>[];
  var _at = 0;
  var _done = false;
  String? _note;

  int get _score => [for (var i = 0; i < (_questions?.length ?? 0); i++) if (_picked[i] == _questions![i].answer) i].length;

  void _start() {
    final qs = DrugQuiz(ref.read(databaseProvider)).make(random: ref.read(quizRandomProvider));
    setState(() {
      if (qs.length < 4) {
        _note = 'Add generic names and formulations to at least 8 medicines in Medicines and prices to make a quiz.';
        return;
      }
      _note = null;
      _questions = qs;
      _picked
        ..clear()
        ..addAll(List.filled(qs.length, null));
      _at = 0;
      _done = false;
    });
  }

  void _pick(int k) {
    if (_picked[_at] != null) return;
    setState(() => _picked[_at] = k);
  }

  void _next() {
    final qs = _questions!;
    if (_at + 1 < qs.length) {
      setState(() => _at++);
      return;
    }
    DrugQuiz(ref.read(databaseProvider)).save(ref.read(sessionProvider), score: _score, total: qs.length, now: ref.read(clockProvider)());
    ref.read(dataVersionProvider.notifier).bump();
    setState(() => _done = true);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final month = dayOf(ref.watch(clockProvider)()).substring(0, 7);
    final board = DrugQuiz(ref.watch(databaseProvider)).board(month);
    final me = ref.watch(sessionProvider).userId;
    return PageFrame(
      title: 'Drug quiz',
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          flex: 3,
          child: _Card(
            child: AnimatedSwitcher(
              duration: Motion.normal,
              switchInCurve: Motion.curve,
              child: KeyedSubtree(
                key: ValueKey('${_questions.hashCode}-$_at-$_done'),
                child: _questions == null ? _intro() : (_done ? _result() : _question()),
              ),
            ),
          ),
        ),
        const SizedBox(width: 20),
        SizedBox(width: 380, child: _Card(child: _board(board, me))),
      ]),
    );
  }

  Widget _intro() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.school_outlined, size: 44, color: Palette.accent),
        const SizedBox(height: 14),
        const Text('Eight questions on the medicines you stock', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text('About three minutes. Works without the internet. Your score goes on the team board.',
            style: TextStyle(fontSize: 15, color: Palette.quiet)),
        const SizedBox(height: 20),
        SizedBox(width: 220, child: TillButton(label: 'Start a quiz', primary: true, onPressed: _start)),
        if (_note != null) ...[
          const SizedBox(height: 14),
          Text(_note!, style: TextStyle(fontSize: 15, color: Palette.amber)),
        ],
        const SizedBox(height: 24),
        Text('Questions are for learning. Always confirm clinical details in Drug information or a trusted reference.',
            style: TextStyle(fontSize: 14, color: Palette.quiet)),
      ]);

  Widget _question() {
    final qs = _questions!;
    final q = qs[_at];
    final picked = _picked[_at];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Text('Question ${_at + 1} of ${qs.length}', style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
        const Spacer(),
        Text('From your medicine list', style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
      ]),
      const SizedBox(height: 8),
      ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: _at / qs.length),
          duration: Motion.normal,
          builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 6, backgroundColor: Palette.line, color: Palette.accent),
        ),
      ),
      const SizedBox(height: 18),
      Text(q.question, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
      const SizedBox(height: 14),
      for (var k = 0; k < q.options.length; k++) _Option(
        key: ValueKey('quiz-option-$k'),
        letter: 'ABCD'[k],
        text: q.options[k],
        state: picked == null
            ? _OptionState.open
            : k == q.answer
                ? _OptionState.right
                : k == picked
                    ? _OptionState.wrong
                    : _OptionState.dim,
        onTap: () => _pick(k),
      ),
      if (picked != null) ...[
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: picked == q.answer ? Palette.goodSoft : Palette.amberSoft,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            '${picked == q.answer ? 'Correct. ' : 'The right answer is ${'ABCD'[q.answer]}: ${q.options[q.answer]}. '}${q.explain}',
            style: const TextStyle(fontSize: 15),
          ),
        ),
      ],
      const SizedBox(height: 14),
      Align(
        alignment: Alignment.centerRight,
        child: SizedBox(
          width: 200,
          child: TillButton(
            label: _at + 1 < qs.length ? 'Next question' : 'See my score',
            primary: true,
            onPressed: picked == null ? null : _next,
          ),
        ),
      ),
    ]);
  }

  Widget _result() {
    final qs = _questions!;
    final score = _score;
    final word = score == qs.length
        ? 'Perfect.'
        : score * 10 >= qs.length * 7
            ? 'Well done.'
            : 'Keep learning. The answers are below.';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(Icons.emoji_events_outlined, size: 38, color: Palette.amber),
        const SizedBox(width: 12),
        Text('$score / ${qs.length}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
        const SizedBox(width: 12),
        Expanded(child: Text(word, style: TextStyle(fontSize: 16, color: Palette.quiet))),
        SizedBox(width: 170, child: TillButton(label: 'Another quiz', primary: true, onPressed: _start)),
      ]),
      const SizedBox(height: 16),
      for (var i = 0; i < qs.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(_picked[i] == qs[i].answer ? Icons.check_circle : Icons.cancel,
                size: 20, color: _picked[i] == qs[i].answer ? Palette.good : Palette.bad),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${i + 1}. ${qs[i].question}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                Text(
                  'Right answer: ${qs[i].options[qs[i].answer]}'
                  '${_picked[i] != qs[i].answer && _picked[i] != null ? '  ·  you chose ${qs[i].options[_picked[i]!]}' : ''}',
                  style: TextStyle(fontSize: 14.5, color: Palette.quiet),
                ),
              ]),
            ),
          ]),
        ),
    ]);
  }

  Widget _board(List<BoardRow> board, String me) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.leaderboard_outlined, size: 20, color: Palette.accent),
          const SizedBox(width: 8),
          const Text('Team board this month', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 12),
        if (board.isEmpty)
          Text('No quizzes yet this month. Take one and your score goes here.', style: TextStyle(fontSize: 15, color: Palette.quiet)),
        for (var i = 0; i < board.length; i++)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
            decoration: BoxDecoration(
              color: board[i].userId == me ? Palette.accentWash : null,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(children: [
              SizedBox(width: 28, child: Text('${i + 1}', style: TextStyle(fontSize: 15, color: Palette.quiet))),
              Expanded(child: Text(board[i].name, style: const TextStyle(fontSize: 15), overflow: TextOverflow.ellipsis)),
              SizedBox(
                width: 90,
                child: Text('${board[i].quizzes} ${board[i].quizzes == 1 ? 'quiz' : 'quizzes'}',
                    textAlign: TextAlign.right, style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
              ),
              SizedBox(
                width: 56,
                child: Text('${board[i].percent}%',
                    textAlign: TextAlign.right, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
      ]);
}

class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(14)),
        child: SingleChildScrollView(child: child),
      );
}

enum _OptionState { open, right, wrong, dim }

class _Option extends StatelessWidget {
  const _Option({super.key, required this.letter, required this.text, required this.state, required this.onTap});
  final String letter;
  final String text;
  final _OptionState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (border, fill, icon) = switch (state) {
      _OptionState.open => (Palette.line, null, null),
      _OptionState.right => (Palette.good, Palette.goodSoft, Icons.check_circle),
      _OptionState.wrong => (Palette.bad, Palette.badSoft, Icons.cancel),
      _OptionState.dim => (Palette.line, null, null),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: fill ?? Colors.transparent,
        shape: RoundedRectangleBorder(side: BorderSide(color: border, width: 1.5), borderRadius: BorderRadius.circular(10)),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: state == _OptionState.open ? onTap : null,
          child: AnimatedOpacity(
            duration: Motion.fast,
            opacity: state == _OptionState.dim ? 0.55 : 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(children: [
                SizedBox(width: 26, child: Text(letter, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Palette.accent))),
                Expanded(child: Text(text, style: const TextStyle(fontSize: 16))),
                if (icon != null) Icon(icon, size: 20, color: border),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
