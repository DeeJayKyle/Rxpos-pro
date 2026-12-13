import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../data/alerts.dart';
import '../theme.dart';

OverlayEntry? _showing;

/// A new alert slides in at the top right, stays eight seconds (longer while the pointer is on it), then slides out;
/// it stays in the bell. One at a time: a newer one replaces it.
void showAlertToast(BuildContext context, Alert alert, {required VoidCallback onOpen}) {
  _showing?.remove();
  _showing = null;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  late final OverlayEntry entry;
  void gone() {
    if (_showing == entry) _showing = null;
    if (entry.mounted) entry.remove();
  }

  entry = OverlayEntry(builder: (_) => _AlertToast(alert: alert, onOpen: onOpen, onGone: gone));
  _showing = entry;
  overlay.insert(entry);
}

class _AlertToast extends StatefulWidget {
  const _AlertToast({required this.alert, required this.onOpen, required this.onGone});
  final Alert alert;
  final VoidCallback onOpen;
  final VoidCallback onGone;
  @override
  State<_AlertToast> createState() => _AlertToastState();
}

class _AlertToastState extends State<_AlertToast> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));
  Timer? _timer;
  bool _hover = false;

  @override
  void initState() {
    super.initState();
    _in.forward();
    _wait();
  }

  void _wait() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 8), () {
      if (!_hover) _leave();
    });
  }

  Future<void> _leave() async {
    _timer?.cancel();
    if (!mounted) return;
    await _in.reverse();
    widget.onGone();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.alert;
    final tone = switch (a.level) { AlertLevel.urgent => Palette.bad, AlertLevel.attention => Palette.amber, _ => Palette.accent };
    final slide = Tween(begin: const Offset(1.15, 0), end: Offset.zero).animate(CurvedAnimation(parent: _in, curve: Curves.easeOutCubic));
    return Positioned(
      top: 84,
      right: 20,
      width: 390,
      child: SlideTransition(
        position: slide,
        child: FadeTransition(
          opacity: _in,
          child: MouseRegion(
            onEnter: (_) => _hover = true,
            onExit: (_) {
              _hover = false;
              _wait();
            },
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: Material(
                  color: Palette.glassFill,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: Palette.glassEdge)),
                  child: IntrinsicHeight(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Container(width: 5, color: tone),
                    Expanded(child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 6, 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(alertGroupIcon(a.group), color: tone, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${a.level.label} · ${a.group.label}', style: TextStyle(fontSize: 12.5, color: tone, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 2),
                            Text(a.title, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: Palette.ink)),
                            const SizedBox(height: 2),
                            Text(a.why, style: TextStyle(fontSize: 14, color: Palette.quiet)),
                          ]),
                        ),
                        IconButton(tooltip: 'Close', iconSize: 18, onPressed: _leave, icon: Icon(Icons.close, color: Palette.quiet)),
                      ]),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () {
                            widget.onOpen();
                            _leave();
                          },
                          child: const Text('Open'),
                        ),
                      ),
                    ]),
                  )),
                  ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

IconData alertGroupIcon(AlertGroup g) => switch (g) {
      AlertGroup.expiry => Icons.event_busy_outlined,
      AlertGroup.stock => Icons.inventory_2_outlined,
      AlertGroup.coldChain => Icons.ac_unit,
      AlertGroup.refills => Icons.autorenew,
      AlertGroup.today => Icons.today_outlined,
    };
