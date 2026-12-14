
import '../screen_size.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../data/setup.dart';
import '../../print/printer.dart';
import '../../state/app_state.dart';
import '../../state/look.dart';
import '../../state/sync_state.dart' show databasePathProvider;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/forms.dart';
import '../../core/device.dart';

/// True until this computer has a pharmacy (its own, or the sample one to try). The app shows the wizard meanwhile.
class SetupNeeded extends Notifier<bool> {
  @override
  bool build() => setupStage(ref.read(databaseProvider)) == SetupStage.fresh;
  void done() => state = false;
}

final setupNeededProvider = NotifierProvider<SetupNeeded, bool>(SetupNeeded.new);

/// Closes RxPos Pro and opens it again, to finish going live. Tests swap it for one that only notes it.
final restartAppProvider = Provider<Future<void> Function()>((ref) => restartApp);

/// A page to open once the owner first signs in after setting up, such as Import medicines.
String? pageAfterSetup;

const _steps = ['Your pharmacy', 'Your PIN', 'Look', 'Printer', 'Medicines'];

/// The first thing a new computer shows: set up the pharmacy in five short steps, or try it with the sample data.
/// With [goLive], the same steps replace the sample data with the real pharmacy.
class SetupWizard extends ConsumerStatefulWidget {
  const SetupWizard({super.key, this.goLive = false});
  final bool goLive;
  @override
  ConsumerState<SetupWizard> createState() => _SetupWizardState();
}

class _SetupWizardState extends ConsumerState<SetupWizard> {
  late int _step = widget.goLive ? 0 : -1; // -1: the welcome
  final _pharmacy = TextEditingController();
  final _branch = TextEditingController();
  final _address = TextEditingController();
  final _phone = TextEditingController();
  final _tin = TextEditingController();
  final _owner = TextEditingController();
  final _pin = TextEditingController();
  final _pin2 = TextEditingController();
  String _look = Looks.defaultId;
  LookMode _mode = LookMode.system;
  int _width = 48;
  String? _printer;
  List<InstalledPrinter>? _printers;
  bool _importAfter = true;
  String? _problem;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // A warning goes once the person starts putting it right.
    for (final c in [_pharmacy, _branch, _owner, _pin, _pin2]) {
      c.addListener(() {
        if (_problem != null && mounted) setState(() => _problem = null);
      });
    }
    if (widget.goLive) {
      // Start from what the sample pharmacy already says, where it is the person's own.
      final db = ref.read(databaseProvider);
      String text(String k) => switch (db.setting(k)) { final String v => v, _ => '' };
      _address.text = text('receipt.address');
      _phone.text = text('receipt.phone');
      _tin.text = text('receipt.tin');
      _width = PrinterSetup.read(db).width;
    }
    _lookForPrinters(ask: false);
  }

  void _lookForPrinters({required bool ask}) {
    ref.read(printerServiceProvider).installed(ask: ask).then((p) {
      if (!mounted) return;
      setState(() {
        _printers = p;
        // The one that looks like a receipt printer is chosen already; the person can change it.
        _printer ??= p.where((x) => x.likely).firstOrNull?.id;
      });
    }).catchError((Object _) {
      if (mounted) setState(() => _printers = const []);
    });
  }

  @override
  void dispose() {
    for (final c in [_pharmacy, _branch, _address, _phone, _tin, _owner, _pin, _pin2]) {
      c.dispose();
    }
    super.dispose();
  }

  SetupDetails get _details => SetupDetails(
        pharmacy: _pharmacy.text,
        branch: _branch.text,
        address: _address.text,
        phone: _phone.text,
        tin: _tin.text,
        ownerName: _owner.text,
        ownerPin: _pin.text,
        look: _look,
        lookMode: _mode.name,
        paperWidth: _width,
        printer: _printer,
        printerMode: _chosenPrinter?.mode ?? PrinterMode.windows,
        printerLabel: _chosenPrinter?.mode == PrinterMode.windows ? '' : _chosenPrinter?.name ?? '',
      );

  InstalledPrinter? get _chosenPrinter => _printers?.where((p) => p.id == _printer).firstOrNull;

  String? _check(int step) {
    final d = _details;
    switch (step) {
      case 0:
        if (d.pharmacy.trim().length < 2) return 'Type the pharmacy\'s name';
        if (d.branch.trim().length < 2) return 'Type the branch, such as the street or town';
      case 1:
        if (d.ownerName.trim().length < 2) return 'Type your name';
        final weak = d.problem();
        if (weak != null) return weak;
        if (_pin.text != _pin2.text) return 'The two PINs are not the same';
    }
    return null;
  }

  void _next() {
    final p = _check(_step);
    setState(() => _problem = p);
    if (p == null) setState(() => _step++);
  }

  void _try() {
    startTrying(ref.read(databaseProvider), now: ref.read(clockProvider)());
    ref.read(setupNeededProvider.notifier).done();
  }

  Future<void> _finish() async {
    final d = _details;
    final p = d.problem();
    if (p != null) {
      setState(() => _problem = p);
      return;
    }
    setState(() => _busy = true);
    final db = ref.read(databaseProvider);
    final now = ref.read(clockProvider)();
    try {
      if (widget.goLive) {
        final path = ref.read(databasePathProvider);
        if (path == null) throw StateError('This copy of RxPos Pro cannot restart itself. Use the installed app.');
        stageGoLive(db, path, d, now: now);
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (c) => AlertDialog(
            title: const Text('Ready to go live'),
            content: const SizedBox(
              width: 440,
              child: Text('RxPos Pro closes and opens again on your own pharmacy. The sample data is kept in a file beside it, '
                  'in case you want to look back at it.', style: TextStyle(fontSize: 15.5, height: 1.4)),
            ),
            actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Restart now'))],
          ),
        );
        await ref.read(restartAppProvider)();
        return;
      }
      startPharmacy(db, d, now: now);
      if (_importAfter) pageAfterSetup = 'stock.import';
      ref.read(lookChoiceProvider.notifier).pick(_look);
      ref.read(lookChoiceProvider.notifier).setMode(_mode);
      ref.read(dataVersionProvider.notifier).bump();
      ref.read(setupNeededProvider.notifier).done();
    } catch (e) {
      if (mounted) setState(() => _problem = '$e'.replaceFirst('Bad state: ', '').replaceFirst('Invalid argument(s): ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Palette.page,
      body: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(context.isCompact ? 8 : 24),
          child: Container(
            width: 920,
            constraints: const BoxConstraints(minHeight: 560),
            decoration: Palette.softBox(radius: 20, fill: Palette.card),
            clipBehavior: Clip.antiAlias,
            child: _step < 0 ? _welcome() : _steps5(),
          ),
        ),
      ),
    );
  }

  Widget _welcome() => Padding(
        padding: context.isCompact ? const EdgeInsets.fromLTRB(20, 24, 20, 20) : const EdgeInsets.fromLTRB(48, 44, 48, 40),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('RxPos Pro', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Palette.accent, letterSpacing: 1)),
          const SizedBox(height: 10),
          const Text('Welcome. Let\'s get your pharmacy selling.', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text('Everything is kept on this ${onAndroid ? 'device' : 'computer'}. You can change any of it later in Settings.',
              style: TextStyle(fontSize: 16.5, color: Palette.quiet)),
          const SizedBox(height: 32),
          // Side by side on a wide screen, one over the other on a phone.
          if (context.isCompact)
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_setUpChoice(), const SizedBox(height: 16), _tryChoice()])
          else
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: _setUpChoice()),
              const SizedBox(width: 20),
              Expanded(child: _tryChoice()),
            ]),
        ]),
      );

  Widget _setUpChoice() => _BigChoice(
                icon: Icons.storefront_outlined,
                title: 'Set up my pharmacy',
                body: 'Five short steps: your pharmacy, your PIN, a look, the printer and your medicines. About five minutes.',
                primary: true,
                onTap: () => setState(() => _step = 0),
              );

  Widget _tryChoice() => _BigChoice(
                icon: Icons.science_outlined,
                title: 'Try it with sample data first',
                body: 'A sample pharmacy with 32 medicines and two people to sign in as. When you are ready, one button clears '
                    'it and sets up your own.',
                onTap: _try,
              );

  Widget _steps5() {
    // On a phone the step list is hidden, so nothing needs the row's height measured first (that measuring cannot
    // cope with widgets that lay out by the room they get).
    final compact = context.isCompact;
    final row = Row(crossAxisAlignment: context.isNarrow ? CrossAxisAlignment.start : CrossAxisAlignment.stretch, children: [
          // On a phone the list of steps gives way to a "Step 2 of 5" line over the step.
          if (!context.isCompact) Container(
            width: 250,
            color: Palette.menu,
            padding: const EdgeInsets.fromLTRB(26, 34, 20, 26),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.goLive ? 'Go live' : 'Set up', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Palette.menuMark, letterSpacing: 1)),
              const SizedBox(height: 6),
              Text('RxPos Pro', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Palette.menuInk)),
              const SizedBox(height: 30),
              for (var i = 0; i < _steps.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Row(children: [
                    Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i < _step ? Palette.menuMark : (i == _step ? Palette.menuInk : Colors.transparent),
                        border: Border.all(color: i <= _step ? Colors.transparent : Palette.menuQuiet),
                      ),
                      child: i < _step
                          ? Icon(Icons.check, size: 16, color: Palette.menu)
                          : Text('${i + 1}', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: i == _step ? Palette.menu : Palette.menuQuiet)),
                    ),
                    const SizedBox(width: 12),
                    Text(_steps[i],
                        style: TextStyle(fontSize: 15.5, color: i == _step ? Palette.menuInk : Palette.menuQuiet, fontWeight: i == _step ? FontWeight.w600 : null)),
                  ]),
                ),
              const Spacer(),
              if (widget.goLive)
                Text('The sample data is put aside, not lost.', style: TextStyle(fontSize: 13.5, color: Palette.menuQuiet)),
            ]),
          ),
          Expanded(
            child: Padding(
              padding: context.isCompact ? const EdgeInsets.fromLTRB(18, 20, 18, 16) : const EdgeInsets.fromLTRB(40, 34, 40, 26),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (context.isCompact) ...[
                  Text('${widget.goLive ? 'Go live' : 'Set up'} · step ${_step + 1} of ${_steps.length}: ${_steps[_step]}',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Palette.accent)),
                  const SizedBox(height: 8),
                ],
                Text(_titles[_step], style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(_leads[_step], style: TextStyle(fontSize: 15.5, color: Palette.quiet, height: 1.35)),
                const SizedBox(height: 22),
                _body(),
                const SizedBox(height: 16),
                if (_problem != null) Text(_problem!, style: TextStyle(color: Palette.bad, fontSize: 15)),
                const SizedBox(height: 10),
                Row(children: [
                  if (_step > 0 || !widget.goLive)
                    TextButton(
                      onPressed: _busy ? null : () => setState(() {
                            _problem = null;
                            _step--;
                          }),
                      child: const Text('Back'),
                    ),
                  if (widget.goLive && _step == 0) TextButton(onPressed: () => Navigator.maybePop(context), child: const Text('Not yet')),
                  const Spacer(),
                  SizedBox(
                    width: 200,
                    child: TillButton(
                      label: _step < _steps.length - 1 ? 'Next' : (widget.goLive ? 'Go live' : 'Start selling'),
                      primary: true,
                      onPressed: _busy ? null : (_step < _steps.length - 1 ? _next : _finish),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
        ]);
    // Narrower than a laptop the segment buttons measure their own room, which an even height can't ask of them.
    return context.isNarrow ? row : IntrinsicHeight(child: row);
  }

  static const _titles = ['Your pharmacy', 'Your PIN', 'Choose a look', 'The receipt printer', 'Your medicines'];
  List<String> get _leads => [
        'As it should read at the top of receipts and invoices.',
        'You are the owner: you can do everything, and set what each person may do. Choose a PIN only you know.',
        'Five looks, each in light and dark. Anyone can change it later from the sun button at the top.',
        'Most pharmacies use 80 mm paper. You can find and test the printer later in Settings too.',
        widget.goLive
            ? 'Your own pharmacy starts with no medicines. Import them from a spreadsheet, or add them one by one.'
            : 'Bring in your medicines, prices and opening stock from a spreadsheet, or add them one by one.',
      ];

  /// Two fields side by side, or one over the other on a phone.
  Widget _pair(Widget a, Widget b) => context.isCompact
      ? Column(children: [a, b])
      : Row(children: [Expanded(child: a), const SizedBox(width: 16), Expanded(child: b)]);

  Widget _body() => switch (_step) {
        0 => Column(children: [
            _Field('Pharmacy name', _pharmacy, hint: 'Herbert Pharmacy', autofocus: true),
            _Field('Branch', _branch, hint: 'Kampala Road'),
            _Field('Address', _address, hint: 'Plot 12, Kampala Road, Kampala'),
            _pair(_Field('Phone', _phone, hint: '0772 123456'), _Field('TIN (optional)', _tin, hint: 'URA tax number')),
          ]),
        1 => Column(children: [
            _Field('Your name', _owner, hint: 'As your staff know you', autofocus: true),
            _pair(_Field('PIN, 4 to 6 digits', _pin, pin: true), _Field('The same PIN again', _pin2, pin: true)),
          ]),
        2 => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 12, runSpacing: 12, children: [
              for (final f in Looks.families)
                _LookTile(family: f, chosen: f.id == _look, onTap: () => setState(() => _look = f.id)),
            ]),
            const SizedBox(height: 18),
            Choice<LookMode>(
              options: [for (final m in [LookMode.light, LookMode.dark, LookMode.system]) (m, m.label)],
              value: _mode,
              onChanged: (m) => setState(() => _mode = m),
            ),
          ]),
        3 => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Paper', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Choice<int>(options: const [(48, '80 mm, the usual'), (32, '58 mm, small')], value: _width, onChanged: (w) => setState(() => _width = w)),
            const SizedBox(height: 18),
            const Text('Printer', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            if (_printers == null)
              Text('Looking for printers…', style: TextStyle(color: Palette.quiet))
            else
              SizedBox(
                width: 420,
                child: DropdownButtonFormField<String?>(
                  initialValue: _printer,
                  isExpanded: true,
                  decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('Choose later in Settings')),
                    for (final p in _printers!) DropdownMenuItem<String?>(value: p.id, child: Text(p.likely ? '${p.name}  (receipt printer)' : p.name)),
                  ],
                  onChanged: (v) => setState(() => _printer = v),
                ),
              ),
            if (onAndroid && _printers != null) ...[
              const SizedBox(height: 6),
              // Bluetooth printers show once Android allows it; Android asks the first time this is tapped.
              TextButton.icon(
                onPressed: () {
                  setState(() => _printers = null);
                  _lookForPrinters(ask: true);
                },
                icon: const Icon(Icons.bluetooth_searching),
                label: const Text('Look for Bluetooth and USB printers'),
              ),
            ],
          ]),
        _ => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Pick(
              chosen: _importAfter,
              icon: Icons.upload_file_outlined,
              title: 'Import them from a spreadsheet',
              body: 'Opens Import medicines when you first sign in. Excel: File, Save As, CSV.',
              onTap: () => setState(() => _importAfter = true),
            ),
            const SizedBox(height: 10),
            _Pick(
              chosen: !_importAfter,
              icon: Icons.edit_note_outlined,
              title: 'Add them one by one later',
              body: 'From Stock, Medicines and prices. The dashboard keeps a list of what is left to set up.',
              onTap: () => setState(() => _importAfter = false),
            ),
          ]),
      };
}

class _Field extends StatelessWidget {
  const _Field(this.label, this.controller, {this.hint, this.pin = false, this.autofocus = false});
  final String label;
  final TextEditingController controller;
  final String? hint;
  final bool pin;
  final bool autofocus;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: TextField(
          controller: controller,
          autofocus: autofocus,
          obscureText: pin,
          maxLength: pin ? 6 : null,
          keyboardType: pin ? TextInputType.number : null,
          inputFormatters: pin ? [FilteringTextInputFormatter.digitsOnly] : null,
          decoration: InputDecoration(labelText: label, hintText: hint, counterText: '', border: const OutlineInputBorder()),
        ),
      );
}

class _BigChoice extends StatelessWidget {
  const _BigChoice({required this.icon, required this.title, required this.body, required this.onTap, this.primary = false});
  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onTap;
  final bool primary;
  @override
  // A card too narrow for its words at the usual height (a phone, a tablet upright) takes the height its words need.
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) => _card(context, box.hasBoundedWidth && box.maxWidth < 380));

  Widget _card(BuildContext context, bool narrow) => Material(
        color: primary ? Palette.hero : Palette.page,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            height: context.isCompact || narrow ? null : 230,
            padding: EdgeInsets.all(context.isCompact ? 18 : 26),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: primary ? Colors.transparent : Palette.line)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, size: 34, color: primary ? Palette.menuMark : Palette.accent),
              const SizedBox(height: 18),
              Text(title, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: primary ? Palette.onHero : Palette.ink)),
              const SizedBox(height: 8),
              Text(body, style: TextStyle(fontSize: 15, height: 1.4, color: primary ? Palette.onHero.withValues(alpha: 0.8) : Palette.quiet)),
              if (context.isCompact || narrow) const SizedBox(height: 8) else const Spacer(),
              Align(alignment: Alignment.bottomRight, child: Icon(Icons.arrow_forward, color: primary ? Palette.onHero : Palette.accent)),
            ]),
          ),
        ),
      );
}

class _Pick extends StatelessWidget {
  const _Pick({required this.chosen, required this.icon, required this.title, required this.body, required this.onTap});
  final bool chosen;
  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: chosen ? Palette.accentWash : null,
            border: Border.all(color: chosen ? Palette.accent : Palette.line, width: chosen ? 1.6 : 1),
          ),
          child: Row(children: [
            Icon(icon, color: chosen ? Palette.accent : Palette.quiet, size: 28),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(body, style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
              ]),
            ),
            Icon(chosen ? Icons.radio_button_checked : Icons.radio_button_off, color: chosen ? Palette.accent : Palette.faint),
          ]),
        ),
      );
}

class _LookTile extends StatelessWidget {
  const _LookTile({required this.family, required this.chosen, required this.onTap});
  final LookFamily family;
  final bool chosen;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          width: 186,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: chosen ? Palette.accent : Palette.line, width: chosen ? 2 : 1),
            color: chosen ? Palette.accentWash : null,
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Row(children: [
                Expanded(flex: 3, child: Container(height: 42, color: family.core[0])),
                Expanded(flex: 2, child: Container(height: 42, color: family.core[1])),
                Expanded(child: Container(height: 42, color: family.core[2])),
              ]),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text(family.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600))),
              if (chosen) Icon(Icons.check_circle, size: 18, color: Palette.accent),
            ]),
          ]),
        ),
      );
}

/// Opens the go-live steps over the app, from the dashboard's setup list.
Future<void> openGoLive(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetupWizard(goLive: true), fullscreenDialog: true));

/// Whether this copy can go live from inside the app (the installed app can; tests and previews cannot).
bool canGoLive(WidgetRef ref, AppDatabase db) => ref.watch(databasePathProvider) != null && setupStage(db) == SetupStage.trying;
