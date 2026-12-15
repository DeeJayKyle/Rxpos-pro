import 'package:flutter/foundation.dart';
import 'package:printing/printing.dart';

import '../data/invoice_read.dart';

/// A chosen file of an invoice: a photo or a PDF.
typedef InvoiceFile = ({String name, Uint8List bytes});

/// The pages of the chosen files as pictures ready to read (RxPOS src/invoiceScan.ts invoicePages): each photo as it
/// is, each PDF page drawn as a picture, at most [invoiceMaxPages] in all. Throws [FormatException] with the reason.
Future<List<String>> invoicePages(List<InvoiceFile> files) async {
  final out = <String>[];
  for (final f in files) {
    if (out.length >= invoiceMaxPages) break;
    if (f.name.toLowerCase().endsWith('.pdf') || _isPdf(f.bytes)) {
      // about 2000 pixels down an A4 page
      try {
        await for (final page in Printing.raster(f.bytes, dpi: 170)) {
          final png = await page.toPng();
          final url = await compute(invoicePage, png);
          if (url != null) out.add(url);
          if (out.length >= invoiceMaxPages) break;
        }
      } on FormatException {
        rethrow;
      } on Object {
        throw FormatException('${f.name} could not be opened as a PDF');
      }
      continue;
    }
    final url = await compute(invoicePage, f.bytes);
    if (url == null) throw FormatException('${f.name} is not a photo. Choose a photo (JPG or PNG) or a PDF of the invoice.');
    out.add(url);
  }
  return out;
}

bool _isPdf(Uint8List b) => b.length > 4 && b[0] == 0x25 && b[1] == 0x50 && b[2] == 0x44 && b[3] == 0x46; // %PDF
