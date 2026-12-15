import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../calls/calls.dart';
import '../state/app_state.dart';
import 'theme.dart';

/// The call screen over the whole app, as in RxPOS: who, how the call stands, and its buttons. Nothing shows without a call.
/// Put it in a Positioned.fill on top of the app.
class CallOverlay extends ConsumerStatefulWidget {
  const CallOverlay({super.key});

  @override
  ConsumerState<CallOverlay> createState() => _CallOverlayState();
}

class _CallOverlayState extends ConsumerState<CallOverlay> {
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final call = ref.watch(callProvider);
    // the talk time counts up while the call is live
    if (call?.status == CallStatus.live) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _tick?.cancel();
      _tick = null;
    }
    if (call == null) return const SizedBox.shrink();
    final calls = ref.read(callProvider.notifier);
    final now = ref.read(clockProvider)();
    final initials = call.peerName
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0])
        .join()
        .toUpperCase();
    final ringing = call.status == CallStatus.ringing && !call.outgoing;
    final talking = const [
      CallStatus.calling,
      CallStatus.connecting,
      CallStatus.live,
    ].contains(call.status);

    Widget round(
      String label,
      IconData icon,
      Color bg,
      Color fg,
      VoidCallback onTap,
    ) => Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: Material(
          color: bg,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 60,
              height: 60,
              child: Icon(icon, color: fg, size: 24),
            ),
          ),
        ),
      ),
    );

    return ColoredBox(
      color: const Color(0xB8050C14),
      child: Center(
        child: Container(
          width: 340,
          padding: const EdgeInsets.fromLTRB(22, 28, 22, 24),
          decoration: BoxDecoration(
            color: Palette.card,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Palette.line),
            boxShadow: const [
              BoxShadow(
                color: Color(0x40000000),
                blurRadius: 30,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 88,
                height: 88,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Palette.accent,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  initials,
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    color: Palette.onAccent,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                call.peerName,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (ringing) ...[
                    Icon(
                      Icons.phone_callback_rounded,
                      size: 15,
                      color: Palette.quiet,
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    call.label(now),
                    key: const ValueKey('call-status'),
                    style: TextStyle(
                      color: Palette.quiet,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              if (call.reason != null) ...[
                const SizedBox(height: 14),
                Text(
                  call.reason!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14, height: 1.4),
                ),
                const SizedBox(height: 12),
                TextButton(onPressed: calls.close, child: const Text('Close')),
              ],
              const SizedBox(height: 20),
              if (ringing)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    round(
                      'Decline',
                      Icons.call_end_rounded,
                      Palette.bad,
                      Colors.white,
                      calls.decline,
                    ),
                    round(
                      'Answer',
                      Icons.call_rounded,
                      Palette.good,
                      Colors.white,
                      calls.answer,
                    ),
                  ],
                )
              else if (talking)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    round(
                      call.muted ? 'Unmute' : 'Mute',
                      call.muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                      call.muted ? Palette.ink : Palette.accentWash,
                      call.muted ? Palette.card : Palette.ink,
                      calls.toggleMute,
                    ),
                    round(
                      'Hang up',
                      Icons.call_end_rounded,
                      Palette.bad,
                      Colors.white,
                      calls.hangUp,
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
