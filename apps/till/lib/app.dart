import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'state/look.dart';
import 'state/touch_state.dart';
import 'ui/rxpos_sign_in.dart';
import 'ui/widgets/day_picker.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';
import 'ui/widgets/problem_note.dart';
import 'ui/widgets/fit_screen.dart';

class RxPosApp extends ConsumerStatefulWidget {
  const RxPosApp({super.key});

  @override
  ConsumerState<RxPosApp> createState() => _RxPosAppState();
}

class _RxPosAppState extends ConsumerState<RxPosApp> with WidgetsBindingObserver {
  final _screen = GlobalKey();
  ui.Image? _before; // the last frame of the old look, fading out over the new one
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _before?.dispose();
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
    ref.watch(dayStyleProvider); // a new way of writing days redraws every page
    final look = ref.watch(lookProvider);
    final now = Palette.now;
    if (look.id != now.id || look.dark != now.dark) {
      // Light to dark and back: the old colours fade into the new ones over 250 ms instead of jumping.
      if (look.dark != now.dark && MediaQuery.maybeDisableAnimationsOf(context) != true) _snapshot();
      Palette.use(look);
      WidgetsBinding.instance.addPostFrameCallback((_) => _repaintAll());
    }
    // A new computer signs in with RxPOS first, which downloads its pharmacy; no person's text size applies until then.
    final setup = ref.watch(startNeededProvider);
    final scale = setup ? 1.0 : ref.watch(textSizeProvider).scale;
    final touch = !setup && ref.watch(touchModeProvider);
    final fit = ref.watch(fitSmallScreensProvider);
    final app = MaterialApp(
      title: 'RxPos Pro',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: appMessenger,
      theme: touch ? buildTheme(look).copyWith(visualDensity: touchDensity, materialTapTargetSize: MaterialTapTargetSize.padded) : buildTheme(look),
      themeAnimationDuration: Motion.normal,
      localizationsDelegates: const [UgandaMaterialLocalizations.delegate, DefaultWidgetsLocalizations.delegate],
      // Each person's text size (Normal, Large, Larger) scales every word on the screen.
      builder: (context, child) {
        final page = scale == 1.0 ? child! : MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!);
        // A small Android tablet or phone shows the same page, shrunk to fit.
        return fit ? FitScreen(child: page) : page;
      },
      home: setup ? const RxposSignInScreen() : const Shell(),
    );
    final before = _before;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(fit: StackFit.expand, children: [
        RepaintBoundary(key: _screen, child: app),
        if (before != null)
          IgnorePointer(
            child: TweenAnimationBuilder<double>(
              key: ValueKey(before),
              tween: Tween(begin: 1, end: 0),
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              onEnd: () => setState(() {
                _before?.dispose();
                _before = null;
              }),
              builder: (_, o, _) => Opacity(opacity: o, child: RawImage(image: before, fit: BoxFit.fill)),
            ),
          ),
      ]),
    );
  }

  /// Takes the screen as it is now, before the new colours are drawn.
  void _snapshot() {
    final box = _screen.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary || !box.hasSize) return;
    try {
      final image = box.toImageSync(pixelRatio: View.of(context).devicePixelRatio);
      _before?.dispose();
      _before = image;
    } on Object {
      // no fade then; the colours simply change
    }
  }
}
