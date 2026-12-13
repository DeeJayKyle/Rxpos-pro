import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../print/print_jobs.dart';
import '../../print/printer.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/forms.dart';
import '../widgets/page_frame.dart';

/// Settings > Tills and printers: the receipt printer, the cash drawer and what the till does by default.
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
  bool busy = false;
  PrintOutcome? last;
  bool dirty = false;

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

  Future<void> _find() async {
    setState(() => looking = true);
    final list = await ref.read(printerServiceProvider).installed();
    if (!mounted) return;
    setState(() {
      installed = list;
      looking = false;
    });
  }

  PrinterSetup get _current =>
      setup.copyWith(host: host.text.trim(), port: int.tryParse(port.text.trim()) ?? 9100);

  void _change(PrinterSetup s) => setState(() {
        setup = s;
        dirty = true;
      });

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
      dirty = false;
    });
    notify(context, 'Saved');
  }

  Future<void> _run(Future<PrintOutcome> Function() job) async {
    setState(() => busy = true);
    final r = await job();
    if (!mounted) return;
    setState(() {
      busy = false;
      last = r;
    });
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
      title: 'Tills and printers',
      trailing: SizedBox(width: 160, child: TillButton(label: dirty ? 'Save changes' : 'Saved', primary: dirty, onPressed: dirty ? _save : null)),
      child: ListView(children: [
        FormSection(
          title: 'Receipt printer',
          note: 'The cash drawer plugs into the printer, so it opens through the printer too.',
          children: [
            FormRow(
              label: 'How this PC prints',
              controlWidth: 560,
              child: Choice<PrinterMode>(
                options: [for (final m in PrinterMode.values) (m, m.label)],
                value: s.mode,
                onChanged: (m) => _change(s.copyWith(mode: m)),
              ),
            ),
            if (s.mode == PrinterMode.windows)
              FormRow(
                label: 'Printer',
                help: looking
                    ? 'Looking for printers...'
                    : installed.isEmpty
                        ? 'No printers found in Windows. Install the printer\'s driver, then look again.'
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
                child: FormText(controller: host, hint: '192.168.1.50', onChanged: (_) => setState(() => dirty = true)),
              ),
              FormRow(
                label: 'Port',
                help: 'Almost always 9100',
                controlWidth: 140,
                child: FormText(controller: port, digitsOnly: true, onChanged: (_) => setState(() => dirty = true)),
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
              const SizedBox(height: 8),
              Row(children: [
                SizedBox(
                  width: 220,
                  child: TillButton(
                      label: 'Print a test page', onPressed: busy ? null : () => _run(() => ref.read(printJobsProvider).test(_current))),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 220,
                  child: TillButton(
                    label: 'Open the drawer',
                    onPressed: busy || dirty ? null : () => _run(() => ref.read(printJobsProvider).drawer()),
                  ),
                ),
                const SizedBox(width: 16),
                if (busy) const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                if (!busy && last != null)
                  Expanded(
                    child: Text(last!.message,
                        style: TextStyle(fontSize: 15.5, color: last!.ok ? Palette.good : Palette.bad)),
                  ),
              ]),
              if (dirty)
                Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Save changes before opening the drawer.', style: TextStyle(fontSize: 14, color: Palette.quiet)),
                ),
              const SizedBox(height: 10),
            ],
          ],
        ),
        FormSection(
          title: 'At the till',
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
            FormRow(
              label: 'Quick cash amounts',
              help: 'Up to four, shown as buttons on the pay screen beside Exact',
              child: FormText(controller: quick, hint: '5,000, 10,000, 20,000, 50,000', onChanged: (_) => setState(() => dirty = true)),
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
      ]),
    );
  }
}
