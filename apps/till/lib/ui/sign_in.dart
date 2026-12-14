import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/clock.dart';
import '../data/audit.dart';
import '../data/device_prefs.dart';
import '../data/people.dart';
import '../data/seed.dart';
import '../state/app_state.dart';
import 'nav.dart';
import 'screen_size.dart';
import 'theme.dart';
import 'widgets/glass.dart';

/// The sign-in screen: pick your name, type your PIN. It covers the till whenever it is locked.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> with SingleTickerProviderStateMixin {
  final _focus = FocusNode();
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  Timer? _tick;
  String? _picked;
  String _pin = '';
  String? _message;
  bool _messageBad = false;
  bool _wrong = false; // the dots turn red and shake before they clear
  bool _caps = false;
  bool _numOff = false;

  @override
  void initState() {
    super.initState();
    // the clock and the minutes left on a lock move on by themselves
    _tick = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _shake.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _pick(String id) => setState(() {
        _picked = id;
        _pin = '';
        _wrong = false;
        _message = null;
        _focus.requestFocus();
      });

  void _digit(String d) {
    if (_picked == null || _pin.length >= 8) return;
    setState(() {
      if (_wrong) _pin = '';
      _wrong = false;
      _pin += d;
      _message = null;
    });
  }

  void _back() {
    if (_pin.isEmpty) return;
    setState(() {
      _wrong = false;
      _pin = _pin.substring(0, _pin.length - 1);
    });
  }

  /// A wrong PIN: the dots go red, shake gently, then empty.
  void _shakeAndClear() {
    setState(() => _wrong = true);
    _shake.forward(from: 0).whenComplete(() {
      if (mounted && _wrong) {
        setState(() {
          _pin = '';
          _wrong = false;
        });
      }
    });
  }

  void _enter() {
    final id = _picked;
    if (id == null || _pin.length < 4 || _wrong) return;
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
        _messageBad = true;
        _message = triesLeft == 1 ? 'Wrong PIN. One more wrong try locks this name for 5 minutes.' : 'Wrong PIN. $triesLeft tries left.';
        _shakeAndClear();
      case PinLocked():
        setState(() {
          _pin = '';
          _message = null; // the lock panel says how long is left
        });
        ref.read(dataVersionProvider.notifier).bump();
      case PinNotSet():
        setState(() {
          _pin = '';
          _messageBad = true;
          _message = 'No PIN set yet. The owner can set one in Settings > Branches, users and roles.';
        });
    }
  }

  /// The owner types their own PIN to let a locked-out person back in early.
  Future<void> _ownerUnlock(Person locked, Person owner) async {
    final ok = await showGlass<bool>(context: context, builder: (_) => _OwnerUnlock(owner: owner, locked: locked));
    if (ok != true || !mounted) return;
    final db = ref.read(databaseProvider);
    People(db).unlock(locked.id, byUserId: owner.id, now: ref.read(clockProvider)());
    ref.read(dataVersionProvider.notifier).bump();
    setState(() {
      _messageBad = false;
      _message = '${locked.name} can sign in again.';
    });
    _focus.requestFocus();
  }

  static final _numpadDigits = {
    PhysicalKeyboardKey.numpad0, PhysicalKeyboardKey.numpad1, PhysicalKeyboardKey.numpad2, PhysicalKeyboardKey.numpad3,
    PhysicalKeyboardKey.numpad4, PhysicalKeyboardKey.numpad5, PhysicalKeyboardKey.numpad6, PhysicalKeyboardKey.numpad7,
    PhysicalKeyboardKey.numpad8, PhysicalKeyboardKey.numpad9,
  };

  /// Caps Lock on, or Num Lock off (the number pad then moves the cursor instead of typing).
  void _lookAtLocks(KeyEvent e) {
    final modes = HardwareKeyboard.instance.lockModesEnabled;
    final caps = modes.contains(KeyboardLockMode.capsLock);
    var numOff = _numOff;
    if (_numpadDigits.contains(e.physicalKey)) {
      final ch = e.character;
      numOff = !(ch != null && RegExp(r'^\d$').hasMatch(ch));
    }
    if (caps != _caps || numOff != _numOff) {
      setState(() {
        _caps = caps;
        _numOff = numOff;
      });
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    _lookAtLocks(e);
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

  Widget _dots() {
    final n = _pin.length < 4 ? 4 : _pin.length;
    final fill = _wrong ? Palette.bad : Palette.ink;
    return AnimatedBuilder(
      animation: _shake,
      builder: (_, child) {
        // three quick swings that die away
        final t = _shake.value;
        final dx = _shake.isAnimating ? math.sin(t * math.pi * 6) * 10 * (1 - t) : 0.0;
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < n; i++)
          AnimatedContainer(
            duration: Motion.fast,
            margin: const EdgeInsets.symmetric(horizontal: 6),
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i < _pin.length ? fill : Colors.transparent,
              border: Border.all(color: _wrong ? Palette.bad : Palette.quiet, width: 1.5),
            ),
          ),
      ]),
    );
  }

  Widget _lockPanel(Person p, DateTime until, DateTime now, Person? owner) {
    final minutes = (until.difference(now).inSeconds / 60).ceil().clamp(1, 999);
    return Column(key: ValueKey('locked-${p.id}'), mainAxisSize: MainAxisSize.min, children: [
      Text(p.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
      const SizedBox(height: 18),
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: Palette.badSoft, borderRadius: BorderRadius.circular(12)),
        child: Column(children: [
          Icon(Icons.lock_clock_outlined, size: 36, color: Palette.bad),
          const SizedBox(height: 8),
          Text(minutes == 1 ? 'Locked for 1 more minute' : 'Locked for $minutes more minutes',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Palette.bad)),
          const SizedBox(height: 6),
          Text('After 5 wrong PINs. Opens again at ${DateFormat('HH:mm').format(until)}. Someone else can sign in meanwhile.',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
        ]),
      ),
      if (owner != null) ...[
        const SizedBox(height: 18),
        OutlinedButton.icon(
          onPressed: () => _ownerUnlock(p, owner),
          icon: const Icon(Icons.lock_open_outlined, size: 20),
          label: Text('${owner.name}: unlock now'),
        ),
      ],
    ]);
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
    final salesToday = db.select('SELECT COUNT(*) AS n FROM sale WHERE day = ?', [dayOf(now)]).first['n'] as int;
    final openSale = ref.watch(cartProvider).lines.length;
    final lockedUntil = picked?.lockedUntil != null && picked!.lockedUntil!.isAfter(now) ? picked.lockedUntil : null;
    final owner = picked == null ? null : people.where((p) => p.role == 'owner' && p.id != picked.id).firstOrNull;
    final keyNote = _numOff
        ? 'Num Lock is off: the number pad will not type. Press Num Lock.'
        : (_caps ? 'Caps Lock is on. It does not change a PIN, but check it before typing names.' : null);
    final compact = context.isCompact;
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: ColoredBox(
        color: Palette.rail,
        child: Center(
          child: SingleChildScrollView(
          padding: EdgeInsets.all(compact ? 8 : 0),
          child: Container(
            width: 980,
            padding: EdgeInsets.all(compact ? 18 : 36),
            decoration: BoxDecoration(
              color: Palette.page,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Palette.line),
            ),
            // On a phone the people come first and the PIN pad under them.
            child: Flex(
                direction: compact ? Axis.vertical : Axis.horizontal,
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: compact ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
                children: [
              _Grow(
                grow: !compact,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  // The lock-screen clock: time, date, pharmacy and how the day is going.
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(DateFormat('HH:mm').format(now),
                        style: const TextStyle(fontSize: 46, fontWeight: FontWeight.w300, height: 1, fontFeatures: [FontFeature.tabularFigures()])),
                    const SizedBox(width: 16),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(DateFormat('EEEE d MMMM').format(now), style: TextStyle(fontSize: 17, color: Palette.quiet)),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  Text(session.pharmacy, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
                  Text('${session.branch} · Till ${session.tillCode} · ${salesToday == 0 ? 'no sales yet today' : salesToday == 1 ? '1 sale today' : '$salesToday sales today'}',
                      style: TextStyle(fontSize: 16, color: Palette.quiet)),
                  if (openSale > 0) ...[
                    const SizedBox(height: 10),
                    Row(children: [
                      Icon(Icons.shopping_basket_outlined, size: 18, color: Palette.accent),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                            'The open sale (${openSale == 1 ? '1 line' : '$openSale lines'}) stays on the till for whoever signs in.',
                            style: TextStyle(fontSize: 14.5, color: Palette.accent)),
                      ),
                    ]),
                  ],
                  const SizedBox(height: 22),
                  const Text('Who is signing in?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 380),
                    child: SingleChildScrollView(
                      child: Wrap(spacing: 10, runSpacing: 14, children: [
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
                    const SizedBox(height: 18),
                    Text(
                      'Sample PINs while the sample data is in use: '
                      '${SampleData.samplePins.entries.map((e) => '${e.key} ${e.value}').join(', ')}.',
                      style: TextStyle(fontSize: 14.5, color: Palette.quiet),
                    ),
                  ],
                ]),
              ),
              const SizedBox(width: 36, height: 24),
              SizedBox(
                width: compact ? null : 320,
                child: AnimatedSwitcher(
                  duration: Motion.normal,
                  child: picked == null
                      ? Padding(
                          key: ValueKey('none'),
                          padding: EdgeInsets.only(top: 80),
                          child: Text('Pick your name, then type your PIN.',
                              textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: Palette.quiet)),
                        )
                      : lockedUntil != null
                          ? _lockPanel(picked, lockedUntil, now, owner)
                          : Column(key: ValueKey(picked.id), mainAxisSize: MainAxisSize.min, children: [
                              Text(picked.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                              const SizedBox(height: 14),
                              _dots(),
                              const SizedBox(height: 10),
                              SizedBox(
                                height: 44,
                                child: _message == null
                                    ? null
                                    : Text(_message!,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 14, color: _messageBad ? Palette.bad : Palette.quiet)),
                              ),
                              _PinPad(onDigit: _digit, onBack: _back, onEnter: _enter, canEnter: _pin.length >= 4 && !_wrong),
                              if (keyNote != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 10),
                                  child: Row(children: [
                                    Icon(Icons.keyboard_outlined, size: 18, color: Palette.amber),
                                    const SizedBox(width: 6),
                                    Expanded(child: Text(keyNote, style: TextStyle(fontSize: 13.5, color: Palette.amber))),
                                  ]),
                                ),
                            ]),
                ),
              ),
            ]),
          ),
          ),
        ),
      ),
    );
  }
}

/// The owner's own PIN, to lift someone else's lock early.
class _OwnerUnlock extends ConsumerStatefulWidget {
  const _OwnerUnlock({required this.owner, required this.locked});
  final Person owner;
  final Person locked;
  @override
  ConsumerState<_OwnerUnlock> createState() => _OwnerUnlockState();
}

class _OwnerUnlockState extends ConsumerState<_OwnerUnlock> {
  final _pin = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  void _go() {
    final db = ref.read(databaseProvider);
    final r = People(db).check(widget.owner.id, _pin.text, now: ref.read(clockProvider)());
    if (r is PinOk) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _pin.clear();
      _error = switch (r) {
        PinWrong(:final triesLeft) => 'Wrong PIN. $triesLeft tries left.',
        PinLocked() => '${widget.owner.name} is locked too after 5 wrong PINs.',
        _ => 'No PIN set for ${widget.owner.name}.',
      };
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Unlock ${widget.locked.name} now?'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${widget.owner.name}, type your own PIN. The audit log will show that you unlocked ${widget.locked.name}.',
                style: TextStyle(fontSize: 15, color: Palette.quiet)),
            const SizedBox(height: 14),
            TextField(
              controller: _pin,
              autofocus: true,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)],
              decoration: InputDecoration(labelText: '${widget.owner.name}\'s PIN', errorText: _error),
              onSubmitted: (_) => _go(),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: _go, child: const Text('Unlock')),
        ],
      );
}

/// A round button with the person's initials, their name and role under it.
class _PersonTile extends StatelessWidget {
  const _PersonTile({required this.name, required this.role, required this.selected, required this.locked, required this.onTap});
  final String name;
  final String role;
  final bool selected;
  final bool locked;
  final VoidCallback onTap;

  static String initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.substring(0, parts.first.length < 2 ? 1 : 2).toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 118,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Stack(clipBehavior: Clip.none, children: [
                AnimatedContainer(
                  duration: Motion.fast,
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? Palette.accent : Palette.accentWash,
                    border: Border.all(color: selected ? Palette.accent : Palette.line, width: selected ? 3 : 1),
                    boxShadow: selected ? [BoxShadow(color: Palette.accent.withValues(alpha: 0.28), blurRadius: 12, offset: const Offset(0, 4))] : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(initials(name),
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: selected ? Palette.onAccent : Palette.ink)),
                ),
                if (locked)
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(color: Palette.bad, shape: BoxShape.circle, border: Border.all(color: Palette.page, width: 2)),
                      child: Icon(Icons.lock, size: 13, color: Palette.onAccent),
                    ),
                  ),
              ]),
              const SizedBox(height: 8),
              Text(name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: selected ? FontWeight.w600 : FontWeight.w500)),
              Text(locked ? 'Locked for now' : role, style: TextStyle(fontSize: 13, color: locked ? Palette.bad : Palette.quiet)),
            ]),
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

/// Its child takes the room left in a row, or only what it needs (a phone, where the row becomes a column).
class _Grow extends StatelessWidget {
  const _Grow({required this.grow, required this.child});
  final bool grow;
  final Widget child;
  @override
  Widget build(BuildContext context) => grow ? Expanded(child: child) : child;
}
