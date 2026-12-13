import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'state/look.dart';
import 'ui/widgets/day_picker.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';
import 'ui/widgets/problem_note.dart';

class RxPosApp extends ConsumerStatefulWidget {
  const RxPosApp({super.key});

  @override
  ConsumerState<RxPosApp> createState() => _RxPosAppState();
}

class _RxPosAppState extends ConsumerState<RxPosApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() =>
      ref.read(platformDarkProvider.notifier).set(WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark);

  /// Every page reads its colours when it builds, so a new look asks every widget to build again; nothing typed is lost.
  void _repaintAll() {
    void visit(Element e) {
      e.markNeedsBuild();
      e.visitChildren(visit);
    }

    if (mounted) (context as Element).visitChildren(visit);
  }

  @override
  Widget build(BuildContext context) {
    final look = ref.watch(lookProvider);
    final now = Palette.now;
    if (look.id != now.id || look.dark != now.dark) {
      Palette.use(look);
      WidgetsBinding.instance.addPostFrameCallback((_) => _repaintAll());
    }
    final scale = ref.watch(textSizeProvider).scale;
    return MaterialApp(
      title: 'RxPos Pro',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: appMessenger,
      theme: buildTheme(look),
      themeAnimationDuration: Motion.normal,
      localizationsDelegates: const [UgandaMaterialLocalizations.delegate, DefaultWidgetsLocalizations.delegate],
      // Each person's text size (Normal, Large, Larger) scales every word on the screen.
      builder: (context, child) {
        if (scale == 1.0) return child!;
        return MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!);
      },
      home: const Shell(),
    );
  }
}
