#ifndef RUNNER_RECEIPT_PRINTER_H_
#define RUNNER_RECEIPT_PRINTER_H_

// Direct receipt printing on Windows: the Windows side of lib/core/printer/receipt_printer.dart (channel
// "rxpos/printer"), like android/.../ReceiptPrinter.kt on Android.
//   list  {kind: "windows"}                         -> [{id, name, likely}] the printers installed in Windows
//   print {mode: "windows", printer: <name>, data} -> the ESC/POS bytes, sent raw through the printer's Windows driver
//   print {mode: "network", host, port, data}       -> the ESC/POS bytes, straight to the printer's IP address
// The cash drawer is plugged into the printer, so it opens with the same bytes. Printing runs off the UI thread, and
// the answer comes back through the window's message loop (OnMessage), so a slow printer never freezes the till.

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// The window message a finished print comes back with.
constexpr UINT kPrintDoneMessage = WM_APP + 0x2A1;

class ReceiptPrinter {
 public:
  ReceiptPrinter(flutter::BinaryMessenger* messenger, HWND window);
  ~ReceiptPrinter();

  // Handles kPrintDoneMessage (on the UI thread). Returns true when it was ours.
  bool OnMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND window_;
};

#endif  // RUNNER_RECEIPT_PRINTER_H_
