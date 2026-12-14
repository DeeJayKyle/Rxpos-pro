import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/setup.dart';
import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../../sync/cloud.dart';
import '../theme.dart';

/// Another PC joining a pharmacy that already uses RxPos Pro. The owner first adds this till in the cloud, which gives
/// a connection code; everything the other tills share then comes down before this PC becomes that till.
/// Returns the till code when it joined.
Future<String?> showJoinPharmacy(BuildContext context) =>
    showDialog<String>(context: context, barrierDismissible: false, builder: (_) => const _JoinDialog());

class _JoinDialog extends ConsumerStatefulWidget {
  const _JoinDialog();
  @override
  ConsumerState<_JoinDialog> createState() => _JoinDialogState();
}

class _JoinDialogState extends ConsumerState<_JoinDialog> {
  final _url = TextEditingController();
  final _id = TextEditingController();
  final _code = TextEditingController();
  final _pharmacy = TextEditingController();
  final _branch = TextEditingController();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    for (final c in [_url, _id, _code, _pharmacy, _branch]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _join() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final cloud = CloudSetup(url: _url.text.trim(), pharmacy: _id.text.trim().toLowerCase(), token: _code.text.trim());
    try {
      final till = await joinPharmacy(ref.read(databaseProvider), cloud, ref.read(cloudTransportProvider),
          pharmacy: _pharmacy.text, branch: _branch.text, now: ref.read(clockProvider));
      if (mounted) Navigator.pop(context, till);
    } on JoinRefused catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(String label, TextEditingController c, {String? hint, bool secret = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          obscureText: secret,
          enableSuggestions: !secret,
          autocorrect: false,
          decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder(), isDense: true),
        ),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Join a pharmacy that already uses RxPos Pro'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                'The owner adds this PC as a new till in the cloud first, and is given its connection code. The medicines, '
                'prices, clients, suppliers, insurers, staff (with their PINs) and settings then come to this PC. Stock does '
                'not: each till receives and counts its own.',
                style: TextStyle(fontSize: 15, height: 1.4, color: Palette.quiet),
              ),
              const SizedBox(height: 16),
              _field('Cloud address', _url, hint: 'https://rxpos-pro.example.workers.dev'),
              _field('Pharmacy id', _id, hint: 'kampala-road'),
              _field('Connection code', _code, secret: true),
              _field('Pharmacy name', _pharmacy, hint: 'As on the receipts'),
              _field('This till\'s branch', _branch, hint: 'Such as Kampala Road'),
              if (_problem != null) Text(_problem!, style: TextStyle(fontSize: 15, color: Palette.bad)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: _busy ? null : _join,
            child: Text(_busy ? 'Bringing the pharmacy over…' : 'Join'),
          ),
        ],
      );
}
