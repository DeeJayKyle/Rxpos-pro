import 'package:flutter/material.dart';

import 'theme.dart';

/// What shows while the pharmacy's data opens: the name, and a quiet line moving. If the data cannot be opened, it
/// says so plainly instead, with what to try.
class SplashApp extends StatelessWidget {
  const SplashApp({super.key, this.problem, this.version = ''});

  /// Why the data could not be opened, when it could not.
  final String? problem;
  final String version;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'RxPos Pro',
        theme: ThemeData(fontFamily: 'Inter'),
        home: Scaffold(
          backgroundColor: Palette.menu,
          body: Center(
            child: SizedBox(
              width: 460,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 76,
                  height: 76,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: Palette.menuMark, borderRadius: BorderRadius.circular(20)),
                  child: Text('Rx', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Palette.menu, letterSpacing: -1)),
                ),
                const SizedBox(height: 22),
                Text('RxPos Pro', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700, color: Palette.menuInk)),
                const SizedBox(height: 8),
                if (problem == null) ...[
                  Text('Opening your pharmacy', style: TextStyle(fontSize: 16, color: Palette.menuQuiet)),
                  const SizedBox(height: 26),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: SizedBox(
                      width: 180,
                      child: LinearProgressIndicator(minHeight: 3, color: Palette.menuMark, backgroundColor: Palette.menuQuiet.withValues(alpha: 0.25)),
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: 10),
                  Text('RxPos Pro could not open the pharmacy\'s data.',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Palette.menuInk)),
                  const SizedBox(height: 10),
                  Text('If RxPos Pro is already open, use that window. Otherwise restart the computer and open it again. '
                      'If it still will not open, call support and read them the line below.',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 15, height: 1.45, color: Palette.menuQuiet)),
                  const SizedBox(height: 16),
                  SelectableText(problem!, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: Palette.menuQuiet)),
                ],
                if (version.isNotEmpty) ...[
                  const SizedBox(height: 40),
                  Text('Version $version', style: TextStyle(fontSize: 13, color: Palette.menuQuiet)),
                ],
              ]),
            ),
          ),
        ),
      );
}
