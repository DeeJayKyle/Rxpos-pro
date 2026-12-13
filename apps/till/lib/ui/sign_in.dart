import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../data/audit.dart';
import '../data/device_prefs.dart';
import '../data/people.dart';
import '../data/seed.dart';
import '../state/app_state.dart';
import 'nav.dart';
import 'theme.dart';

/// The sign-in screen: pick your name, type your PIN. It covers the till whenever it is locked.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _focus = FocusNode();
  String? _picked;
  String _pin = '';
  String? _message;
  bool _messageBad = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _pick(String id) => setState(() {
        _picked = id;
        _pin = '';
        _message = null;
        _focus.requestFocus();
      });

  void _digit(String d) {
    if (_picked == null || _pin.length >= 8) return;
    setState(() {
      _pin += d;
      _message = null;
    });
  }

  void _back() {
    if (_pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  void _enter() {
    final id = _picked;
    if (id == null || _pin.length < 4) return;
    final db = ref.read(databaseProvider);
    final now = ref.read(clockProvider)();
    final result = People(db).check(id, _pin, now: now);
    switch (result) {
      case PinOk():
        final name = People(db).byId(id)?.name ?? '';
        db.transaction(() => audit(db, userId: id, action: 'sign_in', summary: '$name signed in', now: now));
        final before = ref.read(sessionProvider).userId;
        ref.read(sessionProvider.notifier).switchTo(id);
        final s = ref.read(sessionProvider);
        // The same person comes back to where they were; someone else starts on their own first page.
        if (before != id || !mayOpen(s, ref.read(pageProvider))) ref.read(pageProvider.notifier).open(homePageFor(s, chosen: devicePref(ref.read(databaseProvider), 'home.${s.userId}')));
        ref.read(lockedProvider.notifier).unlock();
        ref.read(dataVersionProvider.notifier).bump();
      case PinWrong(:final triesLeft):
        setState(() {
          _pin = '';
          _messageBad = true;
          _message = triesLeft == 1 ? 'Wrong PIN. One more wrong try locks this name for 5 minutes.' : 'Wrong PIN. $triesLeft tries left.';
        });
      case PinLocked(:final until):
        setState(() {
          _pin = '';
          _messageBad = true;
          _message = 'Locked until ${DateFormat('HH:mm').format(until)} after 5 wrong PINs. '
              'Someone else can sign in, or the owner can set a new PIN.';
        });
      case PinNotSet():
        setState(() {
          _pin = '';
          _messageBad = true;
          _message = 'No PIN set yet. The owner can set one in Settings > Branches, users and roles.';
        });
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final ch = e.character;
    if (ch != null && RegExp(r'^\d$').hasMatch(ch)) {
      _digit(ch);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.backspace) {
      _back();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      _enter();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape && _picked != null) {
      setState(() {
        _picked = null;
        _pin = '';
        _message = null;
      });
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    ref.watch(dataVersionProvider);
    final people = People(db).all(activeOnly: true);
    final session = ref.watch(sessionProvider);
    final sample = db.setting('sample_data') == true;
    final picked = _picked == null ? null : people.where((p) => p.id == _picked).firstOrNull;
    final now = ref.watch(clockProvider)();
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: ColoredBox(
        color: Palette.rail,
        child: Center(
          child: Container(
            width: 980,
            padding: const EdgeInsets.all(36),
            decoration: BoxDecoration(
              color: Palette.page,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Palette.line),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(session.pharmacy, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
                  Text('${session.branch} · Till ${session.tillCode}', style: TextStyle(fontSize: 16, color: Palette.quiet)),
                  const SizedBox(height: 26),
                  const Text('Who is signing in?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 420),
                    child: SingleChildScrollView(
                      child: Wrap(spacing: 12, runSpacing: 12, children: [
                        for (final p in people)
                          _PersonTile(
                            name: p.name,
                            role: roleLabel(p.role),
                            selected: p.id == _picked,
                            locked: p.lockedUntil != null && p.lockedUntil!.isAfter(now),
                            onTap: () => _pick(p.id),
                          ),
                      ]),
                    ),
                  ),
                  if (sample) ...[
                    const SizedBox(height: 20),
                    Text(
                      'Sample PINs while the sample data is in use: '
                      '${SampleData.samplePins.entries.map((e) => '${e.key} ${e.value}').join(', ')}.',
                      style: TextStyle(fontSize: 14.5, color: Palette.quiet),
                    ),
                  ],
                ]),
              ),
              const SizedBox(width: 36),
              SizedBox(
                width: 320,
                child: AnimatedSwitcher(
                  duration: Motion.normal,
                  child: picked == null
                      ? Padding(
                          key: ValueKey('none'),
                          padding: EdgeInsets.only(top: 80),
                          child: Text('Pick your name, then type your PIN.',
                              textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: Palette.quiet)),
                        )
                      : Column(key: ValueKey(picked.id), mainAxisSize: MainAxisSize.min, children: [
                          Text(picked.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 14),
                          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                            for (var i = 0; i < (_pin.length < 4 ? 4 : _pin.length); i++)
                              AnimatedContainer(
                                duration: Motion.fast,
                                margin: const EdgeInsets.symmetric(horizontal: 6),
                                width: 16,
                                height: 16,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: i < _pin.length ? Palette.ink : Colors.transparent,
                                  border: Border.all(color: Palette.quiet, width: 1.5),
                                ),
                              ),
                          ]),
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 44,
                            child: _message == null
                                ? null
                                : Text(_message!,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 14, color: _messageBad ? Palette.bad : Palette.quiet)),
                          ),
                          _PinPad(onDigit: _digit, onBack: _back, onEnter: _enter, canEnter: _pin.length >= 4),
                        ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _PersonTile extends StatelessWidget {
  const _PersonTile({required this.name, required this.role, required this.selected, required this.locked, required this.onTap});
  final String name;
  final String role;
  final bool selected;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? Palette.accentSoft : Palette.page,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: selected ? Palette.accent : Palette.line, width: selected ? 2 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(
            width: 180,
            height: 76,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: Palette.accentWash,
                  child: Text(name.isEmpty ? '?' : name[0], style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                    Text(locked ? 'Locked for now' : role,
                        style: TextStyle(fontSize: 13.5, color: locked ? Palette.bad : Palette.quiet)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      );
}

class _PinPad extends StatelessWidget {
  const _PinPad({required this.onDigit, required this.onBack, required this.onEnter, required this.canEnter});
  final ValueChanged<String> onDigit;
  final VoidCallback onBack;
  final VoidCallback onEnter;
  final bool canEnter;

  Widget _key(Widget child, VoidCallback? onTap, {bool primary = false}) => Padding(
        padding: const EdgeInsets.all(5),
        child: Material(
          color: primary ? (onTap == null ? Palette.line : Palette.accent) : Palette.keyCap,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: SizedBox(width: 92, height: 58, child: Center(child: child)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    Widget digit(String d) => _key(Text(d, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w500)), () => onDigit(d));
    return Column(mainAxisSize: MainAxisSize.min, children: [
      for (final row in const [
        ['1', '2', '3'],
        ['4', '5', '6'],
        ['7', '8', '9'],
      ])
        Row(mainAxisSize: MainAxisSize.min, children: [for (final d in row) digit(d)]),
      Row(mainAxisSize: MainAxisSize.min, children: [
        _key(const Icon(Icons.backspace_outlined, size: 22), onBack),
        digit('0'),
        _key(Text('Sign in', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: canEnter ? Palette.onAccent : Palette.quiet)),
            canEnter ? onEnter : null,
            primary: true),
      ]),
    ]);
  }
}
