import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/clock.dart';
import '../../data/catalog.dart';
import '../../data/drug_info.dart';
import '../../print/counselling_pdf.dart';
import '../../print/pdf_output.dart';
import '../../print/receipt.dart';
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/glass.dart';

/// How drug labels are fetched. Tests swap in their own.
final drugInfoFetchProvider = Provider<DrugInfoFetch>((ref) => fetchOpenFda);

/// Stock > Drug information: look a medicine up and read its label, then print a sheet for the client.
class DrugInfoPage extends ConsumerStatefulWidget {
  const DrugInfoPage({super.key});
  @override
  ConsumerState<DrugInfoPage> createState() => _DrugInfoPageState();
}

class _DrugInfoPageState extends ConsumerState<DrugInfoPage> {
  final _search = TextEditingController();
  List<String>? _terms; // what is being shown
  String _shown = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(List<String> terms, String shown) => setState(() {
        _terms = terms;
        _shown = shown;
      });

  @override
  Widget build(BuildContext context) {
    final typed = _search.text.trim();
    final today = dayOf(ref.read(clockProvider)());
    final hits = typed.length < 2 ? const <ProductHit>[] : Catalog(ref.watch(databaseProvider)).search(typed, today, limit: 12);
    return PageFrame(
      title: 'Drug Information',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ToolRow(children: [
          SearchBox(
            controller: _search,
            hint: 'Medicine or generic name',
            width: 420,
            autofocus: true,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(width: 12),
          if (typed.length >= 3)
            FilledButton.tonal(onPressed: () => _open(DrugInfo.terms(typed: typed), typed), child: Text("Search '$typed'")),
        ]),
        if (hits.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final h in hits.where((h) => h.kit == null))
              ActionChip(
                label: Text(h.name, style: const TextStyle(fontSize: 13)),
                onPressed: () => _open(DrugInfo.terms(generic: _genericOf(h.id), name: h.name), h.name),
              ),
          ]),
        ],
        const SizedBox(height: 16),
        Expanded(
          child: _terms == null
              ? Center(
                  child: Text('Type a medicine and pick it, or search the words as typed.',
                      style: TextStyle(fontSize: 16, color: Palette.quiet)))
              : DrugInfoView(key: ValueKey(_terms!.join('|')), terms: _terms!, asked: _shown),
        ),
      ]),
    );
  }

  String _genericOf(String productId) {
    final r = ref.read(databaseProvider).select('SELECT generic FROM product WHERE id = ?', [productId]);
    return r.isEmpty ? '' : r.first['generic']! as String;
  }
}

/// Opens the small drug information window at the till.
Future<void> showDrugInfo(BuildContext context, {required String name, required String generic}) => showGlass<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(name),
        content: SizedBox(width: 720, height: 520, child: DrugInfoView(terms: DrugInfo.terms(generic: generic, name: name), asked: name, compact: true)),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close'))],
      ),
    );

/// Looks [terms] up and shows the label, or why it cannot.
class DrugInfoView extends ConsumerStatefulWidget {
  const DrugInfoView({super.key, required this.terms, required this.asked, this.compact = false});
  final List<String> terms;
  final String asked;
  final bool compact;
  @override
  ConsumerState<DrugInfoView> createState() => _DrugInfoViewState();
}

class _DrugInfoViewState extends ConsumerState<DrugInfoView> {
  DrugInfoResult? _result;
  bool _busy = true;
  String? _printed;

  DrugInfo get _service => DrugInfo(ref.read(databaseProvider), fetch: ref.read(drugInfoFetchProvider));

  @override
  void initState() {
    super.initState();
    // What is saved shows at once; a stale copy is refreshed behind it.
    final now = ref.read(clockProvider)();
    for (final t in widget.terms) {
      final s = _service.saved(t);
      if (s != null && s.$1.state == DrugInfoState.found) {
        _result = s.$1;
        _busy = now.difference(s.$2) >= DrugInfo.keepFound;
        break;
      }
    }
    if (_result == null || _busy) _run();
  }

  Future<void> _run({bool refresh = false}) async {
    setState(() => _busy = true);
    final r = await _service.look(widget.terms, now: ref.read(clockProvider)(), refresh: refresh);
    if (!mounted) return;
    setState(() {
      _busy = false;
      // a failed refresh keeps the copy already on screen
      if (r.state == DrugInfoState.found || _result?.label == null) _result = r;
    });
  }

  Future<void> _print(DrugLabel label) async {
    final db = ref.read(databaseProvider);
    final style = readReceiptStyle(db, width: 48);
    final pdf = await counsellingPdf(label,
        pharmacy: ref.read(sessionProvider).pharmacy, phone: style.phone, at: ref.read(clockProvider)(),
        only: widget.compact ? drugInfoCompact : null);
    final name = 'about-${label.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-')}.pdf';
    await ref.read(pdfOutputProvider)('counselling', name, pdf);
    if (mounted) setState(() => _printed = 'Counselling sheet saved and opened to print');
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    final label = r?.label;
    if (label == null) {
      if (_busy) {
        return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(height: 12),
          Text('Looking it up…', style: TextStyle(fontSize: 15, color: Palette.quiet)),
        ]));
      }
      final (message, button) = switch (r?.state) {
        DrugInfoState.offline => ('No internet connection right now, and this medicine has not been looked up on this till before.', 'Try again'),
        DrugInfoState.failed => ('The drug label service did not answer. It may be busy.', 'Try again'),
        _ => ('No drug label was found for ${widget.asked}. Try the generic name.', 'Look again'),
      };
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(message, textAlign: TextAlign.center, style: TextStyle(fontSize: 15, color: Palette.quiet)),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: () => _run(refresh: true), child: Text(button)),
          const SizedBox(height: 18),
          _Links(term: widget.terms.isEmpty ? widget.asked : widget.terms.first),
        ]),
      );
    }
    final shown = [
      for (final (key, title, _) in drugInfoSections)
        if (label.sections[key] case final text? when !widget.compact || drugInfoCompact.contains(key)) (key, title, text),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: Text(label.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        ),
        AnimatedOpacity(
          opacity: _busy ? 1 : 0,
          duration: Motion.fast,
          child: const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
        const SizedBox(width: 10),
        Text('Saved ${dayFormat().format(label.fetchedAt)}${r!.stale ? ' · could not refresh' : ''}',
            style: TextStyle(fontSize: 13, color: r.stale ? Palette.amber : Palette.faint)),
        const SizedBox(width: 10),
        OutlinedButton.icon(
          onPressed: () => _print(label),
          icon: const Icon(Icons.print_outlined, size: 18),
          label: const Text('Print counselling sheet'),
        ),
      ]),
      if (_printed != null) Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(_printed!, style: TextStyle(fontSize: 13, color: Palette.good)),
      ),
      const SizedBox(height: 10),
      Expanded(
        child: ListView(children: [
          for (final (key, title, text) in shown)
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: Container(
                margin: const EdgeInsets.only(bottom: 6),
                decoration: BoxDecoration(
                  border: Border.all(color: key == 'boxed' ? Palette.bad.withValues(alpha: 0.5) : Palette.line),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ExpansionTile(
                  initiallyExpanded: key == 'uses' || key == 'dosage' || key == 'boxed',
                  tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                  childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  title: Text(title,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: key == 'boxed' ? Palette.bad : Palette.ink)),
                  children: [SelectableText(text, style: const TextStyle(fontSize: 14, height: 1.45))],
                ),
              ),
            ),
          const SizedBox(height: 10),
          _Links(term: label.title),
          const SizedBox(height: 10),
          Text('A summary of the US FDA label. Check local guidelines and the prescriber.',
              style: TextStyle(fontSize: 12, color: Palette.faint)),
        ]),
      ),
    ]);
  }
}

class _Links extends StatelessWidget {
  const _Links({required this.term});
  final String term;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 4, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('Read more:', style: TextStyle(fontSize: 13, color: Palette.quiet)),
        for (final (name, uri) in drugInfoLinks(term))
          TextButton(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
            onPressed: () => launchUrl(uri),
            child: Text(name, style: const TextStyle(fontSize: 13)),
          ),
      ]);
}
