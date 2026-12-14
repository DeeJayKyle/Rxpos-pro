import 'package:barcode/barcode.dart';
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../data/labels.dart';
import '../theme.dart';

/// Logical pixels in a millimetre on a screen at 100% scale (96 to the inch): a label drawn at this is its real size.
const realPxPerMm = 96 / 25.4;

/// One shelf label drawn as it prints, at [pxPerMm] pixels a millimetre, with the same type sizes as the PDF.
class LabelFace extends StatelessWidget {
  const LabelFace({super.key, required this.item, required this.options, required this.pharmacy, this.pxPerMm = realPxPerMm, this.edge = true});
  final LabelItem item;
  final LabelOptions options;
  final String pharmacy;
  final double pxPerMm;
  final bool edge; // a faint line round the label, where the paper is cut

  @override
  Widget build(BuildContext context) {
    final o = options;
    final t = LabelType(o);
    final h = o.size.heightMm * pxPerMm;
    double px(double pt) => pt * 25.4 / 72 * pxPerMm; // points to pixels at this size
    final code = item.barcode;
    final priceRow = Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      if (o.showsPrice) Text('UGX ${shillings(item.price)}', style: TextStyle(fontSize: px(t.price), fontWeight: FontWeight.w700, height: 1.1)),
      if (o.showsPrice) Text(' a ${item.unit}', style: TextStyle(fontSize: px(t.per), height: 1.3)),
      const Spacer(),
      if (o.expiry && item.expiry != null) Text(LabelType.expiry(item.expiry!), style: TextStyle(fontSize: px(t.small))),
    ]);
    return Semantics(
      label: 'Label preview: ${item.name}${o.showsPrice ? ', UGX ${shillings(item.price)}' : ''}',
      child: ExcludeSemantics(
        child: Container(
          width: o.size.widthMm * pxPerMm,
          height: h,
          padding: EdgeInsets.all(LabelType.paddingMm * pxPerMm),
          decoration: BoxDecoration(color: Paper.white, border: edge ? Border.all(color: const Color(0xFFCBD2DC), width: 0.6) : null),
          child: ClipRect(
            child: DefaultTextStyle.merge(
              style: const TextStyle(color: Paper.ink, height: 1.15),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (o.pharmacy)
                  Text(pharmacy, maxLines: 1, overflow: TextOverflow.clip, style: TextStyle(fontSize: px(t.pharmacy), color: Paper.quiet)),
                Flexible(
                  flex: 1000,
                  child: Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: px(t.name), fontWeight: FontWeight.w700)),
                ),
                if (o.barcode) ...[
                  priceRow,
                  const Spacer(),
                  SizedBox(
                    height: h * LabelType.barcodeShare,
                    width: double.infinity,
                    // A medicine with no barcode yet gets one when the labels are made: faded bars stand in for it.
                    child: code != null && code.isNotEmpty
                        ? CustomPaint(painter: _BarcodePainter(code, px(5 * t.scale)))
                        : Opacity(opacity: 0.25, child: CustomPaint(painter: _BarcodePainter('2000000000008', px(5 * t.scale)))),
                  ),
                ] else ...[
                  const Spacer(),
                  priceRow,
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The real bars and digits of a barcode, as the printed label has them.
class _BarcodePainter extends CustomPainter {
  _BarcodePainter(this.code, this.fontPx);
  final String code;
  final double fontPx;

  @override
  void paint(Canvas canvas, Size size) {
    final kind = isEan13(code) ? Barcode.ean13() : Barcode.code128();
    final Iterable<BarcodeElement> parts;
    try {
      parts = kind.make(code, width: size.width, height: size.height, drawText: true, fontHeight: fontPx);
    } on BarcodeException {
      return;
    }
    final ink = Paint()..color = Paper.ink;
    for (final e in parts) {
      if (e is BarcodeBar) {
        if (e.black) canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width, e.height), ink);
      } else if (e is BarcodeText) {
        final tp = TextPainter(
          text: TextSpan(text: e.text, style: TextStyle(fontFamily: 'Inter', fontSize: fontPx, color: Paper.ink, height: 1)),
          textDirection: TextDirection.ltr,
        )..layout();
        final x = switch (e.align) {
          BarcodeTextAlign.left => e.left,
          BarcodeTextAlign.right => e.left + e.width - tp.width,
          BarcodeTextAlign.center => e.left + (e.width - tp.width) / 2,
        };
        tp.paint(canvas, Offset(x, e.top));
      }
    }
  }

  @override
  bool shouldRepaint(_BarcodePainter old) => old.code != code || old.fontPx != fontPx;
}

/// The first A4 page of a sheet of labels, 3 across and 7 down, as it prints, at [pxPerMm].
class LabelSheet extends StatelessWidget {
  const LabelSheet({super.key, required this.items, required this.options, required this.pharmacy, required this.pxPerMm});
  final List<LabelItem> items; // one entry a label, copies already counted out
  final LabelOptions options;
  final String pharmacy;
  final double pxPerMm;
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 210 * pxPerMm,
      height: 297 * pxPerMm,
      padding: EdgeInsets.symmetric(vertical: (297 - 7 * 42.3) / 2 * pxPerMm),
      decoration: BoxDecoration(color: Paper.white, boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 8)]),
      alignment: Alignment.topLeft,
      child: Wrap(children: [
        for (final i in items.take(21)) LabelFace(item: i, options: options, pharmacy: pharmacy, pxPerMm: pxPerMm),
      ]),
    );
  }
}
