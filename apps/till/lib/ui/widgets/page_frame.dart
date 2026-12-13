import 'package:flutter/material.dart';

/// The frame of every page: its title, then on the right the page's search, filters or period and its actions (the
/// main action last and solid), and the page itself.
class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // One header height on every page, so the page itself always starts at the same place.
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(children: [
              Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
              const Spacer(),
              ?trailing,
            ]),
          ),
          const SizedBox(height: 18),
          Expanded(child: child),
        ]),
      );
}
