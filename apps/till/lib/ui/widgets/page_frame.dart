import 'package:flutter/material.dart';

/// The frame of every page: its title, an optional item on the right, and the page itself.
class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
            const Spacer(),
            ?trailing,
          ]),
          const SizedBox(height: 18),
          Expanded(child: child),
        ]),
      );
}
