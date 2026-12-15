
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../calls/calls.dart';
import '../data/audit.dart';
import '../data/database.dart';
import '../data/device_prefs.dart';
import '../data/people.dart';
import '../data/setup.dart' show stageEmpty;
import '../state/app_state.dart';
import '../state/sync_state.dart';
import '../sync/cloud.dart';
import '../sync/rxpos_accounts.dart';
import '../sync/rxpos_link.dart';
import 'nav.dart';
import 'theme.dart';
import '../core/device.dart';

/// True in the app: every computer signs in with RxPOS accounts. Tests that build the app on the sample data leave it
/// off, and sign in with the sample people's PINs.
final rxposSignInProvider = Provider<bool>((ref) => false);

/// The RxPOS cloud a new computer signs in to. The app uses RxPOS's own; a build for checking against a local copy of
/// RxPOS passes --dart-define=RXPOS_URL=http://127.0.0.1:port. A linked computer uses the address it was linked with.
final rxposAddressProvider = Provider<String>((ref) => const String.fromEnvironment('RXPOS_URL', defaultValue: rxposLiveAddress));

/// True until this computer belongs to a pharmacy: the app shows the RxPOS sign-in meanwhile.
class StartNeeded extends Notifier<bool> {
  @override
  bool build() {
    final db = ref.read(databaseProvider);
    return db.isEmpty || (ref.read(rxposSignInProvider) && !rxposLinked(db));
  }

  void done() => state = false;
}

final startNeededProvider = NotifierProvider<StartNeeded, bool>(StartNeeded.new);

/// Closes RxPos Pro and opens it again. Tests swap it for one that only notes it.
final restartAppProvider = Provider<Future<void> Function()>((ref) => restartApp);

/// The sign-in, as in the RxPOS apps: an RxPOS email or username and its password. On a new computer it is the first
/// thing shown and the first sign-in downloads the pharmacy; on the pharmacy's computer it covers the till whenever it
/// is locked, with the people who signed in here before to tap, and their quick PIN if they set one.
class RxposSignInScreen extends ConsumerStatefulWidget {
  const RxposSignInScreen({super.key});
  @override
  ConsumerState<RxposSignInScreen> createState() => _RxposSignInScreenState();
}

class _RxposSignInScreenState extends ConsumerState<RxposSignInScreen> {
  final _login = TextEditingController();
  final _password = TextEditingController();
  final _pharmacy = TextEditingController();
  final _otp = TextEditingController();
  final _pin = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _hide = true;
  bool _needPharmacy = false;
  bool _twoStep = false;
  List<({String code, String name, String role})>? _choices;
  ({String id, String name, String login, bool hasPin})? _picked;
  bool _pinMode = false;
  bool _busy = false;
  String? _doing; // what is happening, while busy
  String? _error;

  @override
  void initState() {
    super.initState();
    _login.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    for (final c in [_login, _password, _pharmacy, _otp, _pin]) {
      c.dispose();
    }
    _passwordFocus.dispose();
    super.dispose();
  }

  AppDatabase get _db => ref.read(databaseProvider);
  String get _url {
    final linked = RxposAccount.read(_db);
    return linked.ready ? linked.url : ref.read(rxposAddressProvider);
  }

  bool get _linked => rxposLinked(_db);

  /// The pharmacy's code goes with the sign-in: the one typed, or this computer's own (usernames are per pharmacy).
  String get _code => _pharmacy.text.trim().isNotEmpty ? _pharmacy.text.trim() : (_linked ? RxposAccount.read(_db).pharmacy : '');

  Future<void> _run(Future<void> Function() fn, {String doing = 'Signing in…'}) async {
    setState(() {
      _busy = true;
      _doing = doing;
      _error = null;
    });
    try {
      await fn();
    } on RxposRefused catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          if (e.needPharmacy) _needPharmacy = true;
        });
      }
    } on CloudOffline catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _doing = null;
        });
      }
    }
  }

  void _signIn({String? pharmacy}) => _run(() async {
        final login = _login.text.trim();
        final password = _password.text;
        if (login.isEmpty) throw RxposRefused('Type your email or username.');
        if (password.isEmpty) throw RxposRefused('Type your password.');
        final RxposLogin reply;
        try {
          reply = await rxposLogin(ref.read(cloudTransportProvider),
              url: _url, login: login, password: password, pharmacy: pharmacy ?? _code, otp: _twoStep ? _otp.text.trim() : null);
        } on CloudOffline {
          // RxPOS cannot be reached: someone who signed in here before signs in with this computer's own check.
          if (!_linked) {
            throw RxposRefused('No internet connection. The first sign-in on this computer needs the internet, to download your pharmacy.');
          }
          _finish(rxposSignInOffline(_db, login, password, now: ref.read(clockProvider)()));
          return;
        }
        switch (reply) {
          case RxposTwoStep():
            setState(() {
              _twoStep = true;
              _otp.clear();
            });
          case RxposChoose(:final pharmacies):
            setState(() => _choices = pharmacies);
          case final RxposSignedIn s:
            await _signedIn(s, login, password);
        }
      });

  Future<void> _signedIn(RxposSignedIn s, String login, String password) async {
    final db = _db;
    final start = rxposStartOf(db);
    if (start == RxposStart.ownData) {
      final here = (db.select('SELECT pharmacy FROM branch LIMIT 1').firstOrNull?['pharmacy'] as String?) ?? 'This pharmacy';
      final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Join $here to ${s.pharmacy} online?'),
          content: SizedBox(
            width: 440,
            child: Text('This computer already holds $here. Its medicines, stock, sales, clients and suppliers go to ${s.pharmacy} '
                'online, and from now on everyone signs in here with their pharmacy account.'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text('Join ${s.pharmacy}')),
          ],
        ),
      );
      if (go != true) return;
    }
    final id = rxposSignedIn(db, s, url: _url, login: login, password: password, now: ref.read(clockProvider)());
    // The person's own pass makes and takes calls for them until the app closes (never kept on disk).
    ref.read(callPassesProvider.notifier).keep(id, s.token);
    if (start != RxposStart.linked) {
      // A new computer takes the pharmacy now: its medicines, stock, clients, suppliers and people.
      setState(() => _doing = 'Downloading ${s.pharmacy}…');
      final r = await ref.read(rxposSyncProvider).run();
      if (r.error != null && mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('Signed in. The rest of ${s.pharmacy} comes when the cloud can be reached: ${r.error}')));
      }
    } else {
      // Fresh accounts and changes from the RxPOS apps, without holding up the sign-in.
      ref.read(rxposSyncProvider).run().ignore();
    }
    _finish(id);
  }

  /// Opens the till for the person who signed in.
  void _finish(String id) {
    final before = ref.read(sessionProvider).userId;
    ref.read(sessionProvider.notifier).switchTo(id);
    final s = ref.read(sessionProvider);
    if (before != id || !mayOpen(s, ref.read(pageProvider))) {
      ref.read(pageProvider.notifier).open(homePageFor(s, chosen: devicePref(_db, 'home.${s.userId}')));
    }
    _password.clear();
    _pin.clear();
    _otp.clear();
    _twoStep = false;
    _choices = null;
    _picked = null;
    _pinMode = false;
    ref.read(lockedProvider.notifier).unlock();
    if (ref.read(startNeededProvider)) ref.read(startNeededProvider.notifier).done();
    ref.read(dataVersionProvider.notifier).bump();
  }

  void _signInPin() => _run(() async {
        final p = _picked;
        if (p == null) return;
        final now = ref.read(clockProvider)();
        switch (People(_db).check(p.id, _pin.text, now: now)) {
          case PinOk():
            _db.transaction(() => audit(_db, userId: p.id, action: 'sign_in', summary: '${p.name} signed in with their PIN', now: now));
            _finish(p.id);
          case PinWrong(:final triesLeft):
            _pin.clear();
            throw RxposRefused(triesLeft == 1 ? 'Wrong PIN. One more wrong try locks it for 5 minutes.' : 'Wrong PIN. $triesLeft tries left.');
          case PinLocked():
            _pin.clear();
            throw RxposRefused('Too many wrong PINs. Use your password.');
          case PinNotSet():
            throw RxposRefused('No PIN is set on this computer for you. Use your password.');
        }
      });

  Future<void> _forgot() async {
    final url = Uri.parse('${_url.endsWith('/') ? _url.substring(0, _url.length - 1) : _url}/${_linked ? RxposAccount.read(_db).pharmacy : ''}#/forgot');
    if (!await launchUrl(url, mode: LaunchMode.externalApplication) && mounted) {
      setState(() => _error = 'Open ${url.host} in a web browser to reset your password, or ask your administrator.');
    }
  }

  Future<void> _clearSample() async {
    final path = ref.read(databasePathProvider);
    if (path == null) return;
    stageEmpty(_db, path);
    await ref.read(restartAppProvider)();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final linked = _linked;
    final account = RxposAccount.read(db);
    final sample = rxposStartOf(db) == RxposStart.sample;
    final recent = linked ? recentRxposPeople(db) : const <({String id, String name, String login, bool hasPin})>[];
    final usernameOnly = _login.text.trim().isNotEmpty && !_login.text.contains('@');
    final showCode = !linked && (_needPharmacy || usernameOnly);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final card = Container(
      width: 430,
      padding: const EdgeInsets.fromLTRB(34, 30, 34, 28),
      decoration: BoxDecoration(
        color: Palette.page,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Palette.line),
        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 30, offset: Offset(0, 12))],
      ),
      child: AutofillGroup(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const _Mark(size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('RxPos Pro', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Palette.ink)),
                Text(linked && account.name.isNotEmpty ? account.name : 'Sign in with your pharmacy account',
                    style: TextStyle(fontSize: 13.5, color: Palette.quiet), overflow: TextOverflow.ellipsis),
              ]),
            ),
          ]),
          const SizedBox(height: 22),
          if (sample) ..._sampleNote() else if (_choices != null) ..._choose() else if (_twoStep) ..._twoStepForm() else if (_pinMode) ..._pinForm() else ..._form(recent, showCode),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Palette.badSoft, borderRadius: BorderRadius.circular(10)),
              child: Text(_error!, style: TextStyle(color: Palette.bad, fontSize: 14.5), semanticsLabel: _error),
            ),
          ],
          if (_busy && _doing != null) ...[
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
              Flexible(child: Text(_doing!, style: TextStyle(color: Palette.quiet, fontSize: 14))),
            ]),
          ],
        ]),
      ),
    );
    return Material(
      color: const Color(0xFF0B1A2E),
      child: Row(children: [
        if (wide) const Expanded(flex: 5, child: _Brand()),
        Expanded(
          flex: 6,
          child: Container(
            color: Palette.rail,
            alignment: Alignment.center,
            child: SingleChildScrollView(padding: const EdgeInsets.all(28), child: card),
          ),
        ),
      ]),
    );
  }

  List<Widget> _form(List<({String id, String name, String login, bool hasPin})> recent, bool showCode) {
    final picked = _picked;
    return [
      if (recent.isNotEmpty && picked == null) ...[
        Wrap(spacing: 10, runSpacing: 10, children: [
          for (final p in recent)
            _Person(
              name: p.name,
              onTap: _busy
                  ? null
                  : () => setState(() {
                        _picked = p;
                        _login.text = p.login;
                        _error = null;
                        _pinMode = p.hasPin;
                        if (!p.hasPin) _passwordFocus.requestFocus();
                      }),
            ),
        ]),
        const SizedBox(height: 16),
      ],
      Text(picked == null ? 'Welcome back' : 'Welcome back, ${picked.name.split(' ').first}',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Palette.ink)),
      const SizedBox(height: 4),
      Text(_linked ? 'Sign in to ${RxposAccount.read(_db).name}' : 'Sign in to your pharmacy with your own account, the same on every till.',
          style: TextStyle(fontSize: 14, color: Palette.quiet)),
      const SizedBox(height: 18),
      if (picked != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() {
              _picked = null;
              _login.clear();
              _password.clear();
            }),
            child: const Text('Use another account'),
          ),
        ),
      TextField(
        key: const ValueKey('rxpos-login'),
        controller: _login,
        autofocus: picked == null,
        enabled: !_busy,
        autofillHints: const [AutofillHints.username, AutofillHints.email],
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(labelText: 'Email or username', hintText: 'you@pharmacy.com or username', prefixIcon: Icon(Icons.mail_outline)),
        onSubmitted: (_) => _passwordFocus.requestFocus(),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const ValueKey('rxpos-password'),
        controller: _password,
        focusNode: _passwordFocus,
        enabled: !_busy,
        obscureText: _hide,
        autofillHints: const [AutofillHints.password],
        decoration: InputDecoration(
          labelText: 'Password',
          prefixIcon: const Icon(Icons.lock_outline),
          suffixIcon: IconButton(
            tooltip: _hide ? 'Show the password' : 'Hide the password',
            icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
            onPressed: () => setState(() => _hide = !_hide),
          ),
        ),
        onSubmitted: (_) => _signIn(),
      ),
      if (showCode) ...[
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('rxpos-pharmacy'),
          controller: _pharmacy,
          enabled: !_busy,
          decoration: const InputDecoration(labelText: 'Pharmacy web address or code', hintText: 'e.g. citycare-ntinda', prefixIcon: Icon(Icons.storefront_outlined)),
          onSubmitted: (_) => _signIn(),
        ),
      ],
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(onPressed: _busy ? null : _forgot, child: const Text('Forgot password?')),
      ),
      const SizedBox(height: 4),
      SizedBox(
        height: 50,
        child: FilledButton.icon(
          key: const ValueKey('rxpos-sign-in'),
          onPressed: _busy ? null : () => _signIn(),
          icon: const Icon(Icons.arrow_forward),
          label: Text(_busy ? 'Signing in…' : 'Sign in', style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
        ),
      ),
      if (picked?.hasPin == true) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _busy ? null : () => setState(() => _pinMode = true),
          icon: const Icon(Icons.pin_outlined),
          label: const Text('Use my PIN for this computer'),
        ),
      ],
      const SizedBox(height: 14),
      Text(
          _linked
              ? 'Accounts are made online: staff by the pharmacy\'s administrator, administrators by the system owner.'
              : 'The first sign-in on this computer needs the internet: it downloads your pharmacy. After that it also works offline.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: Palette.quiet, height: 1.35)),
    ];
  }

  List<Widget> _back(VoidCallback onBack, String label) => [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: _busy ? null : onBack, icon: const Icon(Icons.arrow_back, size: 18), label: Text(label)),
        ),
        const SizedBox(height: 6),
      ];

  List<Widget> _choose() => [
        ..._back(() => setState(() => _choices = null), 'Back'),
        Text('Which pharmacy?', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Palette.ink)),
        const SizedBox(height: 4),
        Text('${_login.text.trim()} works at ${_choices!.length} pharmacies', style: TextStyle(fontSize: 14, color: Palette.quiet)),
        const SizedBox(height: 14),
        for (final c in _choices!)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(14), alignment: Alignment.centerLeft),
              onPressed: _busy
                  ? null
                  : () {
                      setState(() => _choices = null);
                      _pharmacy.text = c.code;
                      _signIn(pharmacy: c.code);
                    },
              child: Row(children: [
                const Icon(Icons.storefront_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
                    Text('${c.code}${c.role.isEmpty ? '' : ' · ${c.role}'}', style: TextStyle(fontSize: 13, color: Palette.quiet)),
                  ]),
                ),
                const Icon(Icons.login),
              ]),
            ),
          ),
      ];

  List<Widget> _twoStepForm() => [
        ..._back(() => setState(() => _twoStep = false), 'Back'),
        Icon(Icons.verified_user_outlined, size: 30, color: Palette.accent),
        const SizedBox(height: 6),
        Text('Two-step sign-in', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Palette.ink)),
        const SizedBox(height: 4),
        Text('Type the 6-digit code from the authenticator app on your phone, or one of your recovery codes.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: Palette.quiet)),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('rxpos-otp'),
          controller: _otp,
          autofocus: true,
          enabled: !_busy,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 24, letterSpacing: 6),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9A-Za-z-]')), LengthLimitingTextInputFormatter(11)],
          decoration: const InputDecoration(hintText: '000000'),
          onSubmitted: (_) => _signIn(),
        ),
        const SizedBox(height: 12),
        SizedBox(height: 48, child: FilledButton(onPressed: _busy ? null : () => _signIn(), child: const Text('Sign in'))),
      ];

  List<Widget> _pinForm() => [
        ..._back(() => setState(() => _pinMode = false), 'Use my password instead'),
        Text('Quick PIN', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Palette.ink)),
        const SizedBox(height: 4),
        Text('The PIN ${_picked?.name ?? 'you'} set on this computer', style: TextStyle(fontSize: 14, color: Palette.quiet)),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('rxpos-pin'),
          controller: _pin,
          autofocus: true,
          enabled: !_busy,
          obscureText: true,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 24, letterSpacing: 8),
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)],
          decoration: const InputDecoration(hintText: 'PIN'),
          onSubmitted: (_) => _signInPin(),
        ),
        const SizedBox(height: 12),
        SizedBox(height: 48, child: FilledButton(onPressed: _busy ? null : _signInPin, child: const Text('Sign in'))),
      ];

  List<Widget> _sampleNote() => [
        Text('Clear the sample pharmacy first', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: Palette.ink)),
        const SizedBox(height: 8),
        Text('This computer holds the sample pharmacy from trying RxPos Pro. It is cleared, so none of it goes to your pharmacy '
            'online, and RxPos Pro opens again for you to sign in. The sample is kept in a file beside the new one.',
            style: TextStyle(fontSize: 14.5, color: Palette.quiet, height: 1.4)),
        const SizedBox(height: 16),
        SizedBox(height: 48, child: FilledButton(onPressed: _busy ? null : _clearSample, child: const Text('Clear it and open again'))),
      ];
}

/// The brand side of the sign-in, as the RxPOS apps show theirs: midnight navy, RxPOS teal, a soft glow.
class _Brand extends StatelessWidget {
  const _Brand();
  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0B1A2E), Color(0xFF0E2A44), Color(0xFF0B5560)],
          ),
        ),
        padding: const EdgeInsets.fromLTRB(56, 48, 48, 36),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            _Mark(size: 36),
            SizedBox(width: 12),
            Text.rich(TextSpan(children: [
              TextSpan(text: 'RxPos ', style: TextStyle(color: Colors.white)),
              TextSpan(text: 'Pro', style: TextStyle(color: Color(0xFF2DD4BF))),
            ]), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          ]),
          const Spacer(),
          const Text.rich(
            TextSpan(children: [
              TextSpan(text: 'Your whole pharmacy,\n', style: TextStyle(color: Colors.white)),
              TextSpan(text: 'live on one screen.', style: TextStyle(color: Color(0xFF5EEAD4), fontStyle: FontStyle.italic)),
            ]),
            style: TextStyle(fontSize: 38, fontWeight: FontWeight.w800, height: 1.15),
          ),
          const SizedBox(height: 16),
          const Text('Fast sales, safe stock and clear figures, on every till of the pharmacy. It keeps selling offline.',
              style: TextStyle(fontSize: 16, color: Color(0xFFB6C6D8), height: 1.45)),
          const SizedBox(height: 22),
          const Wrap(spacing: 10, runSpacing: 10, children: [
            _Chip(Icons.wifi_off, 'Works offline'),
            _Chip(Icons.verified_outlined, 'Batch & expiry'),
            _Chip(Icons.phone_android, 'Mobile Money'),
            _Chip(Icons.sync, 'Every till in step'),
          ]),
          const Spacer(),
          Text('© ${DateTime.now().year} RxPos Pro', style: const TextStyle(fontSize: 13, color: Color(0xFF7F93AA))),
        ]),
      );
}

class _Chip extends StatelessWidget {
  const _Chip(this.icon, this.label);
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(color: const Color(0x1AFFFFFF), borderRadius: BorderRadius.circular(20), border: Border.all(color: const Color(0x26FFFFFF))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: const Color(0xFF5EEAD4)),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(fontSize: 13.5, color: Colors.white)),
        ]),
      );
}

/// The RxPos Pro mark: a teal tile with the Rx.
class _Mark extends StatelessWidget {
  const _Mark({required this.size});
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * 0.28),
          gradient: const LinearGradient(colors: [Color(0xFF14B8A6), Color(0xFF0E7490)]),
        ),
        child: Text('Rx', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size * 0.42)),
      );
}

/// One of the people who signed in on this computer: tap to sign in as them.
class _Person extends StatelessWidget {
  const _Person({required this.name, required this.onTap});
  final String name;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final initials = name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w[0].toUpperCase()).join();
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 74,
        child: Column(children: [
          CircleAvatar(radius: 24, backgroundColor: Palette.accentSoft, child: Text(initials.isEmpty ? '?' : initials, style: TextStyle(color: Palette.accent, fontWeight: FontWeight.w700))),
          const SizedBox(height: 5),
          Text(name.split(' ').first, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: Palette.ink)),
        ]),
      ),
    );
  }
}
