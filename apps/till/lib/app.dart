import 'package:flutter/material.dart';

import 'ui/shell.dart';
import 'ui/theme.dart';

class RxPosApp extends StatelessWidget {
  const RxPosApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'RxPos Pro',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: const Shell(),
      );
}
