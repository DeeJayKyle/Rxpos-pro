import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/audit.dart';
import '../../data/reorder_levels.dart';
import '../../data/settings_restore.dart';
import '../../state/app_state.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/forms.dart';
import '../widgets/glass.dart';
import '../widgets/page_frame.dart';

/// One section of RxPOS's Settings page: its name, what it holds, and the RxPos Pro page those settings are on.
class SettingsSectionLink {
  const SettingsSectionLink(this.name, this.about, this.pageId, this.icon);
  final String name;
  final String about;
  final String pageId;
  final IconData icon;
}

/// RxPOS's Settings groups (src/pages/Settings.tsx), each pointing at where RxPos Pro keeps those settings.
const settingsGroups = <(String, List<SettingsSectionLink>)>[
  ('Pharmacy', [
    SettingsSectionLink('Pharmacy', 'Name, branches, staff and locking the till', 'settings.people', Icons.storefront_outlined),
    SettingsSectionLink('Payment methods', 'Cash, mobile money, card and insurance at the till', 'settings.receipt', Icons.credit_card),
    SettingsSectionLink('Menu', 'Which pages the side menu shows', 'settings.modules', Icons.view_sidebar_outlined),
  ]),
  ('Selling & stock', [
    SettingsSectionLink('Receipts & stock', 'Printing, packs, expiry warnings and reordering', 'settings.receipt', Icons.print_outlined),
  ]),
  ('Alerts & messages', [
    SettingsSectionLink('Messages & recovery', 'Texts to clients go through the RxPOS cloud once it is linked', 'settings.cloud', Icons.sms_outlined),
    SettingsSectionLink('Alerts & storage', 'Expiry warnings, the light or dark screen and the computer\'s storage', 'settings.look', Icons.notifications_outlined),
  ]),
  ('Online & data', [
    SettingsSectionLink('Online & Mobile Money', 'The pharmacy\'s cloud and sharing with the RxPOS apps', 'settings.cloud', Icons.cloud_outlined),
    SettingsSectionLink('Data & backup', 'Backups, and your data as spreadsheets', 'settings.cloud', Icons.backup_outlined),
  ]),
  ('More', [
    SettingsSectionLink('Loyalty & vouchers', 'Points clients earn and spend, vouchers', 'sales.loyalty', Icons.card_giftcard_outlined),
    SettingsSectionLink('Look and colours', 'Light or dark, colours and text size', 'settings.look', Icons.palette_outlined),
    SettingsSectionLink('This device', 'Printer, screen, sounds and the client screen', 'settings.tills', Icons.devices_outlined),
    SettingsSectionLink('Users & roles', 'Staff accounts and what each role may do', 'settings.people', Icons.manage_accounts_outlined),
  ]),
];

/// Settings, as RxPOS lays it out: Quick switches that save at once, then each group of settings.
class SettingsHomePage extends ConsumerWidget {
  const SettingsHomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final settings = ref.watch(settingsProvider);
    final session = ref.watch(sessionProvider);
    final shown = {for (final s in visibleSections(session)) for (final p in s.pages) p.id};

    // A quick switch saves at once, like RxPOS's, and goes in the audit log.
    void quick(String key, String words, bool on) {
      db.transaction(() {
        db.setSetting(key, on);
        audit(db, userId: session.userId, action: 'settings_change', summary: '$words: ${on ? 'on' : 'off'}', now: ref.read(clockProvider)());
      });
      ref.read(dataVersionProvider.notifier).bump();
    }

    Widget link(SettingsSectionLink l) => Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            key: Key('settings-${l.name}'),
            leading: Icon(l.icon, color: Palette.accent),
            title: Text(l.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            subtitle: Text(l.about, style: TextStyle(fontSize: 14, color: Palette.quiet)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => ref.read(pageProvider.notifier).open(l.pageId),
          ),
        );

    return PageFrame(
      title: 'Settings',
      child: ListView(children: [
        Text('${session.pharmacy} · shared by every till (this computer\'s own options are in This Device & Updates)',
            style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
        const SizedBox(height: 14),
        FormSection(title: 'Quick switches', note: 'Each saves at once, for every till.', children: [
          FormSwitch(
            label: 'Print receipts automatically',
            help: 'After each sale',
            value: settings.printReceipt,
            onChanged: (v) => quick('till.print_receipt', 'Print receipts automatically', v),
          ),
          FormSwitch(
            label: 'Blind cash-up',
            help: 'Cashiers count the cash before seeing the total',
            value: settings.blindCashUp,
            onChanged: (v) => quick('shift.blind', 'Blind cash-up', v),
          ),
          FormSwitch(
            label: 'Open a shift before selling',
            help: 'The till asks for the float first',
            value: settings.shiftRequired,
            onChanged: (v) => quick('shift.required', 'Open a shift before selling', v),
          ),
          FormSwitch(
            label: 'Automatic reorder levels',
            help: 'Set every week from sales',
            value: LevelRule.read(db).on,
            onChanged: (v) => quick('order.auto_levels', 'Automatic reorder levels', v),
          ),
        ]),
        for (final (group, links) in settingsGroups)
          if (links.any((l) => shown.contains(l.pageId))) ...[
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 8),
              child: Text(group.toUpperCase(), style: TextStyle(fontSize: 13, letterSpacing: .6, fontWeight: FontWeight.w700, color: Palette.quiet)),
            ),
            for (final l in links)
              if (shown.contains(l.pageId)) link(l),
          ],
        if (session.role == 'owner') ...[
          const SizedBox(height: 18),
          FormSection(title: 'Danger zone', children: [
            FormRow(
              label: 'Restore default settings',
              help: 'Every setting except the pharmacy details',
              controlWidth: 220,
              child: OutlinedButton.icon(
                key: const Key('restore-settings'),
                style: OutlinedButton.styleFrom(foregroundColor: Palette.bad),
                icon: const Icon(Icons.restore),
                label: const Text('Restore defaults'),
                onPressed: () => _restore(context, ref),
              ),
            ),
          ]),
        ],
      ]),
    );
  }

  Future<void> _restore(BuildContext context, WidgetRef ref) async {
    final ok = await showGlass<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Restore every setting to its default?'),
        content: const SizedBox(
          width: 460,
          child: Text('Receipt, stock, message, alert and payment-method settings go back to their defaults on every till. '
              'The pharmacy\'s address, phone, TIN, logo and VAT registration are kept, and so are this till\'s printer, '
              'cloud and backups. Sales, stock and records are not touched.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            key: const Key('restore-settings-yes'),
            style: FilledButton.styleFrom(backgroundColor: Palette.bad),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Restore defaults'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final n = restoreDefaultSettings(ref.read(databaseProvider), userId: ref.read(sessionProvider).userId, now: ref.read(clockProvider)());
    ref.read(dataVersionProvider.notifier).bump();
    notify(context, n == 0 ? 'Every setting was already at its default' : 'Default settings restored ($n changed)');
  }
}
