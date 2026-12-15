import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../print/print_jobs.dart';
import '../../print/printer.dart';
import '../../data/database.dart';
import '../../state/sounds_state.dart';
import '../../state/touch_state.dart';
import '../../state/app_state.dart';
import '../../state/customer_display.dart';
import '../theme.dart';
import '../widgets/updates.dart' show UpdateRow;
import '../widgets/common.dart';
import '../widgets/forms.dart';
import '../widgets/page_frame.dart';
import '../widgets/key_sheet.dart' show showKeySheet;
import '../widgets/table.dart' show forgetPages;
import '../shell.dart' show appVersion;
import '../../core/device.dart';

/// This Device & Updates: the receipt printer, the cash drawer and what the till does by default.
class PrintersPage extends ConsumerStatefulWidget {
  const PrintersPage({super.key});
  @override
  ConsumerState<PrintersPage> createState() => _PrintersPageState();
}

class _PrintersPageState extends ConsumerState<PrintersPage> {
  late PrinterSetup setup = ref.read(printerSetupProvider);
  late final host = TextEditingController(text: setup.host);
  late final port = TextEditingController(text: '${setup.port}');
  late final quick = TextEditingController(text: ref.read(settingsProvider).quickCash.map(shillings).join(', '));
  List<InstalledPrinter> installed = const [];
  bool looking = false;
  String? busy; // the test that is running: printer, drawer or display
  final _results = <String, PrintOutcome>{}; // each test's result, shown beside its button
  final _unsaved = <String>{};
  bool get dirty => _unsaved.isNotEmpty;
  static const _printerSection = 'Receipt printer', _tillSection = 'At the till';

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void dispose() {
    host.dispose();
    port.dispose();
    quick.dispose();
    super.dispose();
  }

  String? _findProblem; // Bluetooth off, or not allowed yet, on Android

  Future<void> _find() async {
    setState(() => looking = true);
    var list = const <InstalledPrinter>[];
    String? problem;
    try {
      list = await ref.read(printerServiceProvider).installed();
    } on PrintFailed catch (e) {
      problem = e.message;
    }
    if (!mounted) return;
    setState(() {
      installed = list;
      _findProblem = problem;
      looking = false;
    });
  }

  PrinterSetup get _current =>
      setup.copyWith(host: host.text.trim(), port: int.tryParse(port.text.trim()) ?? 9100);

  void _change(PrinterSetup s) => setState(() {
        setup = s;
        _unsaved.add(_printerSection);
      });

  void _touch(String section) => setState(() => _unsaved.add(section));

  /// Paper, cutting and copies go back to how RxPos Pro comes; which printer it is stays.
  void _resetPrinter() {
    const usual = PrinterSetup();
    port.text = '${usual.port}';
    _change(setup.copyWith(width: usual.width, cut: usual.cut, copies: usual.copies, port: usual.port, drawerPin: usual.drawerPin));
  }

  void _resetTill() {
    const usual = Settings();
    _setTill('till.print_receipt', usual.printReceipt);
    _setTill('till.open_drawer', usual.openDrawer);
    quick.text = usual.quickCash.map(shillings).join(', ');
    _touch(_tillSection);
  }

  List<int>? _quickAmounts() {
    final parts = quick.text.split(RegExp(r'[,;\s]+')).where((p) => p.trim().isNotEmpty).toList();
    final out = <int>[];
    for (final p in parts) {
      final v = parseShillings(p);
      if (v == null || v <= 0) return null;
      out.add(v);
    }
    return out.take(4).toList();
  }

  void _save() {
    final amounts = _quickAmounts();
    if (amounts == null) {
      notify(context, 'Quick cash amounts must be whole shillings, like 5,000, 10,000, 20,000');
      return;
    }
    final s = _current;
    if (s.mode == PrinterMode.network && (s.port < 1 || s.port > 65535)) {
      notify(context, 'The printer port must be between 1 and 65535 (usually 9100)');
      return;
    }
    final db = ref.read(databaseProvider);
    db.transaction(() {
      s.save(db);
      db.setSetting('till.quick_cash', amounts);
    });
    ref.read(dataVersionProvider.notifier).bump();
    setState(() {
      setup = s;
      _unsaved.clear();
    });
    notify(context, 'Saved');
  }

  Future<void> _run(String test, Future<PrintOutcome> Function() job) async {
    setState(() {
      busy = test;
      _results.remove(test);
    });
    final r = await job();
    if (!mounted) return;
    setState(() {
      busy = null;
      _results[test] = r;
    });
  }

  /// Opens the client screen and puts a short test sale on it.
  Future<PrintOutcome> _testDisplay() async {
    final link = ref.read(customerDisplayProvider);
    final problem = await link.show();
    if (problem != null) return PrintOutcome.failed(problem);
    final pharmacy = ref.read(sessionProvider).pharmacy;
    link.push(DisplayView(kind: 'sale', pharmacy: pharmacy, lines: const [('Test line', '1', 1000)], total: 1000));
    return const PrintOutcome.done('The client screen opened with a test line of UGX 1,000. Check it on the second screen.');
  }

  /// A test button with its result beside it.
  Widget _test(String test, String label, Future<PrintOutcome> Function()? job, {String? blocked}) {
    final r = _results[test];
    return Row(mainAxisAlignment: MainAxisAlignment.end, children: [
      if (busy == test) const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
      if (busy != test && (r != null || blocked != null))
        Flexible(
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            if (r != null) ...[
              Icon(r.ok ? Icons.check_circle_outline : Icons.error_outline, size: 20, color: r.ok ? Palette.good : Palette.bad),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(r?.message ?? blocked!,
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 15, color: r == null ? Palette.quiet : (r.ok ? Palette.good : Palette.bad))),
            ),
          ]),
        ),
      const SizedBox(width: 14),
      SizedBox(width: 220, child: TillButton(label: label, onPressed: busy != null || job == null ? null : () => _run(test, job))),
    ]);
  }

  void _setTill(String key, bool v) {
    ref.read(databaseProvider).setSetting(key, v);
    ref.read(dataVersionProvider.notifier).bump();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final session = ref.watch(sessionProvider);
    final s = setup;
    final names = {for (final p in installed) p.name};
    return PageFrame(
      title: 'This Device & Updates',
      trailing: SizedBox(width: 160, child: TillButton(label: dirty ? 'Save changes' : 'Saved', primary: dirty, onPressed: dirty ? _save : null)),
      child: ListView(children: [
        FormSection(
          title: _printerSection,
          note: 'The cash drawer plugs into the printer, so it opens through the printer too.',
          unsaved: _unsaved.contains(_printerSection),
          onReset: _resetPrinter,
          resetBody: 'Paper width, cutting and copies go back to how RxPos Pro comes. Which printer it is stays. '
              'Nothing is saved until you press Save changes.',
          children: [
            FormRow(
              label: 'How this $deviceWord prints',
              controlWidth: 560,
              child: Choice<PrinterMode>(
                options: [for (final m in ref.watch(printerModesProvider)) (m, m.label)],
                // A Windows till's choice restored onto a tablet (or the other way) shows as no printer until one is picked.
                value: ref.watch(printerModesProvider).contains(s.mode) ? s.mode : PrinterMode.none,
                onChanged: (m) => _change(s.copyWith(mode: m)),
              ),
            ),
            if (s.mode == PrinterMode.windows || s.mode == PrinterMode.bluetooth)
              FormRow(
                label: 'Printer',
                help: looking
                    ? 'Looking for printers...'
                    : _findProblem != null
                        ? _findProblem!
                        : installed.isEmpty
                            ? (s.mode == PrinterMode.bluetooth
                                ? 'No paired printers. Pair the printer in Android\'s Bluetooth settings, then look again.'
                                : 'No printers found in Windows. Install the printer\'s driver, then look again.')
                            : 'Receipt printers are marked',
                controlWidth: 460,
                child: Row(children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: names.contains(s.name) ? s.name : null,
                      isExpanded: true,
                      hint: Text(s.name.isEmpty ? 'Choose a printer' : '${s.name} (not found now)'),
                      items: [
                        for (final p in installed)
                          DropdownMenuItem(
                            value: p.name,
                            child: Text('${p.name}${p.likely ? '  · receipt printer' : ''}${p.isDefault ? '  · default' : ''}',
                                overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) => _change(s.copyWith(name: v ?? '')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(tooltip: 'Look again', onPressed: looking ? null : _find, icon: const Icon(Icons.refresh)),
                ]),
              ),
            if (s.mode == PrinterMode.network) ...[
              FormRow(
                label: 'Printer IP address',
                help: 'Printed on the printer\'s self-test page, like 192.168.1.50',
                child: FormText(controller: host, hint: '192.168.1.50', onChanged: (_) => _touch(_printerSection)),
              ),
              FormRow(
                label: 'Port',
                help: 'Almost always 9100',
                controlWidth: 140,
                child: FormText(controller: port, digitsOnly: true, onChanged: (_) => _touch(_printerSection)),
              ),
            ],
            if (s.mode != PrinterMode.none) ...[
              FormRow(
                label: 'Paper width',
                child: Choice<int>(
                  options: const [(32, '58 mm'), (48, '80 mm')],
                  value: s.width,
                  onChanged: (w) => _change(s.copyWith(width: w)),
                ),
              ),
              FormSwitch(label: 'Cut the paper after each receipt', value: s.cut, onChanged: (v) => _change(s.copyWith(cut: v))),
              FormRow(
                label: 'Copies of each receipt',
                child: Choice<int>(
                  options: const [(1, '1'), (2, '2'), (3, '3')],
                  value: s.copies,
                  onChanged: (c) => _change(s.copyWith(copies: c)),
                ),
              ),
              FormRow(
                label: 'Test the printer',
                controlWidth: 560,
                child: _test('printer', 'Print a test page', () => ref.read(printJobsProvider).test(_current)),
              ),
              FormRow(
                label: 'Drawer wired to',
                controlWidth: 560,
                child: Choice<int>(
                  options: const [(2, 'Pin 2 (most drawers)'), (5, 'Pin 5')],
                  value: s.drawerPin,
                  onChanged: (v) => _change(s.copyWith(drawerPin: v)),
                ),
              ),
              FormRow(
                label: 'Test the cash drawer',
                controlWidth: 560,
                child: _test('drawer', 'Open the drawer', dirty ? null : () => ref.read(printJobsProvider).drawer(),
                    blocked: dirty ? 'Save changes first.' : null),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
        FormSection(
          title: _tillSection,
          unsaved: _unsaved.contains(_tillSection),
          onReset: _resetTill,
          resetBody: 'Receipts print for every sale, the drawer opens for cash, and the quick cash amounts go back to '
              '5,000, 10,000, 20,000 and 50,000. The two switches change at once; save the amounts.',
          children: [
            FormSwitch(
              label: 'Print a receipt for every sale',
              help: 'The cashier can still switch it off for one sale on the pay screen',
              value: settings.printReceipt,
              onChanged: (v) => _setTill('till.print_receipt', v),
            ),
            FormSwitch(
              label: 'Open the cash drawer when cash is taken',
              value: settings.openDrawer,
              onChanged: (v) => _setTill('till.open_drawer', v),
            ),
            FormSwitch(
              label: 'Sounds when scanning',
              help: 'A soft beep when a scan adds a line, a low tone when nothing matches. This computer only.',
              value: ref.watch(scanSoundsProvider),
              onChanged: (v) {
                ref.read(scanSoundsProvider.notifier).set(v);
                if (v) ref.read(tillSoundsProvider).found();
              },
            ),
            FormSwitch(
              label: 'Touch screen',
              help: 'Bigger buttons and rows, and a number pad on Pay, for a till worked by finger. This computer only.',
              value: ref.watch(touchModeProvider),
              onChanged: (v) => ref.read(touchModeProvider.notifier).set(v),
            ),
            FormRow(
              label: 'Quick cash amounts',
              help: 'Up to four, shown as buttons on the pay screen beside Exact',
              child: FormText(controller: quick, hint: '5,000, 10,000, 20,000, 50,000', onChanged: (_) => _touch(_tillSection)),
            ),
          ],
        ),
        FormSection(
          title: 'Client screen',
          note: onAndroid
              ? 'On a tablet with a second screen facing the client (a dual-screen till), it shows each line, the total and the change. Open it from Options on the till.'
              : 'A second screen facing the client shows each line, the total and the change. Open it from Options on the till.',
          children: [
            FormRow(
              label: 'Test the client screen',
              controlWidth: 560,
              child: _test('display', 'Show a test', _testDisplay),
            ),
          ],
        ),
        FormSection(
          title: 'This till',
          children: [
            FormRow(label: 'Till code', help: 'Starts every document number made here', child: Text(session.tillCode, style: const TextStyle(fontSize: 16))),
            FormRow(label: 'Branch', child: Text(session.branch, style: const TextStyle(fontSize: 16))),
          ],
        ),
        FormSection(
          title: 'App version',
          note: onAndroid
              ? 'A new version comes as a new APK; install it over this one. Sales, stock and settings stay. RxPos Pro looks for one '
                  'by itself every few hours and says so at the top.'
              : 'A new version comes as a new installer; run it over this one. Sales, stock and settings stay. RxPos Pro looks for one '
                  'by itself every few hours and says so at the top.',
          children: [
            FormRow(label: 'This $deviceWord runs', child: const Text('RxPos Pro $appVersion', style: TextStyle(fontSize: 16))),
            const FormRow(label: 'Newer version', child: UpdateRow()),
          ],
        ),
        FormSection(
          title: 'Keyboard and layout',
          children: [
            FormRow(
              label: 'Keyboard',
              help: 'Every key the till and the pages answer to',
              child: OutlinedButton.icon(
                  onPressed: () => showKeySheet(context, session), icon: const Icon(Icons.keyboard_outlined, size: 18), label: const Text('See every key')),
            ),
            FormRow(
              label: 'Layout',
              help: 'Each page opens again on its first tab, period and filters',
              child: OutlinedButton.icon(
                key: const Key('reset-layout'),
                onPressed: () {
                  forgetPages();
                  notify(context, 'This computer\'s layout is back to how it first was');
                },
                icon: const Icon(Icons.restart_alt, size: 18),
                label: const Text('Reset this device\'s layout'),
              ),
            ),
          ],
        ),
      ]),
    );
  }
}
