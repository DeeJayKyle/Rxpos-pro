// This device → Receipt printer (the React app's src/components/PrinterCard.tsx): how this till reaches its thermal
// receipt printer (print dialog, Bluetooth, USB, a Windows printer or network), the paper width, the cash drawer, and
// a test print.
// Kept on this device only (lib/core/printer/receipt_printer.dart).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/device_settings.dart';
import '../../../core/data/pharmacy_providers.dart';
import '../../../core/printer/receipt_printer.dart';

class ReceiptPrinterCard extends ConsumerStatefulWidget {
  const ReceiptPrinterCard({super.key});
  @override
  ConsumerState<ReceiptPrinterCard> createState() => _ReceiptPrinterCardState();
}

class _ReceiptPrinterCardState extends ConsumerState<ReceiptPrinterCard> {
  List<FoundPrinter>? _found;
  bool _busy = false;
  String _note = '';
  bool _noteBad = false;
  final _host = TextEditingController();
  final _port = TextEditingController();
  bool _filled = false;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _save(PrinterSettings p) => ref.read(deviceValueProvider(printerKey).notifier).set(p.encode());

  Future<void> _run(String done, Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _note = '';
    });
    try {
      await job();
      if (mounted) {
        setState(() {
          _note = done;
          _noteBad = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _note = '$e';
          _noteBad = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _find(String mode) => _run('', () async {
        final list = [...await ref.read(receiptPrinterProvider).list(mode)];
        list.sort((a, b) => (b.likely ? 1 : 0) - (a.likely ? 1 : 0));
        if (mounted) setState(() => _found = list);
        if (list.isEmpty) {
          throw PrinterException(switch (mode) {
            'bluetooth' => 'No paired Bluetooth printers. Switch the printer on, pair it in Android settings, then look again.',
            'windows' => "No printers installed in Windows. Install the receipt printer's driver, then look again.",
            _ => 'No USB printer found: plug it in and switch it on.',
          });
        }
      });

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(printerSettingsProvider);
    final st = ref.watch(settingsProvider).value;
    final printer = ref.read(receiptPrinterProvider);
    if (!_filled && ref.watch(deviceValueProvider(printerKey)).hasValue) {
      _filled = true;
      _host.text = p.host;
      _port.text = '${p.port}';
    }
    final small = Theme.of(context).textTheme.bodySmall;
    return Card(
      key: const Key('receipt-printer'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.print_outlined, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text('Receipt printer', style: Theme.of(context).textTheme.titleMedium)),
          ]),
          const SizedBox(height: 8),
          Text('Print receipts straight to a thermal receipt printer, without the print dialog, and open the cash drawer after a cash sale.', style: small),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: ValueKey('printer-mode-${p.mode}'),
            isExpanded: true,
            initialValue: p.mode,
            decoration: const InputDecoration(labelText: 'How this device reaches the printer'),
            items: [for (final (v, l) in printerModes()) DropdownMenuItem(value: v, child: Text(l))],
            onChanged: _busy
                ? null
                : (v) {
                    setState(() => _found = null);
                    _save(p.copyWith(mode: v));
                  },
          ),
          if (p.mode == 'bluetooth' || p.mode == 'usb' || p.mode == 'windows') ...[
            const SizedBox(height: 8),
            Text(p.name.isNotEmpty ? 'Printer: ${p.name}' : p.address.isNotEmpty ? 'Printer: ${p.address}' : 'No printer chosen yet'),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('printer-find'),
                onPressed: _busy ? null : () => _find(p.mode),
                icon: const Icon(Icons.search),
                label: Text(switch (p.mode) {
                  'bluetooth' => 'Choose a paired printer',
                  'windows' => 'Choose the receipt printer',
                  _ => 'Find the USB printer',
                }),
              ),
            ),
            for (final f in _found ?? const <FoundPrinter>[])
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(f.likely ? Icons.print : Icons.devices_other),
                title: Text(f.name),
                subtitle: p.mode == 'windows' ? null : Text(f.id),
                trailing: (switch (p.mode) { 'bluetooth' => p.address, 'windows' => p.name, _ => p.usb }) == f.id ? const Icon(Icons.check) : null,
                onTap: () {
                  _save(switch (p.mode) {
                    'bluetooth' => p.copyWith(address: f.id, name: f.name),
                    'windows' => p.copyWith(name: f.id),
                    _ => p.copyWith(usb: f.id, name: f.name),
                  });
                  setState(() => _found = null);
                },
              ),
          ],
          if (p.mode == 'network') ...[
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                flex: 3,
                child: TextField(
                  key: const Key('printer-host'),
                  controller: _host,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(labelText: 'Printer IP address', hintText: 'e.g. 192.168.1.50'),
                  onChanged: (v) => _save(p.copyWith(host: v.trim())),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const Key('printer-port'),
                  controller: _port,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Port'),
                  onChanged: (v) => _save(p.copyWith(port: int.tryParse(v.trim()) ?? 9100)),
                ),
              ),
            ]),
          ],
          if (p.direct) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<int>(
              key: ValueKey('printer-paper-${p.paper}'),
              isExpanded: true,
              initialValue: p.paper == 58 || p.paper == 80 ? p.paper : 0,
              decoration: const InputDecoration(labelText: 'Paper width'),
              items: const [
                DropdownMenuItem(value: 0, child: Text("The pharmacy's setting")),
                DropdownMenuItem(value: 80, child: Text('80 mm')),
                DropdownMenuItem(value: 58, child: Text('58 mm')),
              ],
              onChanged: (v) => _save(p.copyWith(paper: v ?? 0)),
            ),
            SwitchListTile(
              key: const Key('printer-kick'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Open the cash drawer after a cash sale'),
              subtitle: const Text('The drawer is plugged into the printer'),
              value: p.kick,
              onChanged: (v) => _save(p.copyWith(kick: v)),
            ),
            if (p.kick)
              Row(children: [
                const Text('Drawer pin'),
                const SizedBox(width: 12),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [ButtonSegment(value: 2, label: Text('2 (most)')), ButtonSegment(value: 5, label: Text('5'))],
                  selected: {p.kickPin},
                  onSelectionChanged: (v) => _save(p.copyWith(kickPin: v.first)),
                ),
              ]),
            SwitchListTile(
              key: const Key('printer-cut'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Cut the paper after each receipt'),
              value: p.cut,
              onChanged: (v) => _save(p.copyWith(cut: v)),
            ),
            Wrap(spacing: 8, runSpacing: 6, children: [
              FilledButton.icon(
                key: const Key('printer-test'),
                onPressed: _busy ? null : () => _run('Test page sent to the printer.', () => printer.testPrint(p, st: st)),
                icon: const Icon(Icons.receipt_long, size: 18),
                label: const Text('Test print'),
              ),
              OutlinedButton.icon(
                key: const Key('printer-drawer'),
                onPressed: _busy ? null : () => _run('Drawer opened.', () async => printer.openDrawer(p, always: true)),
                icon: const Icon(Icons.point_of_sale, size: 18),
                label: const Text('Open drawer'),
              ),
            ]),
          ],
          if (_busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
          if (_note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_note, style: TextStyle(color: _noteBad ? Theme.of(context).colorScheme.error : null)),
            ),
        ]),
      ),
    );
  }
}
