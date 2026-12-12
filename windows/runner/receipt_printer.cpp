// winsock2 has to come before anything that includes windows.h (which would bring in the older winsock).
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <winspool.h>

#include "receipt_printer.h"

#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Result = flutter::MethodResult<EncodableValue>;

// One print at a time, so two receipts never mix on the paper.
std::mutex print_mutex;

// A finished print, passed back to the UI thread through the window message.
struct PrintJob {
  std::unique_ptr<Result> result;
  std::string error;  // empty: printed
};

std::wstring Wide(const std::string& s) {
  if (s.empty()) return std::wstring();
  int n = ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(n, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), n);
  return w;
}

std::string Utf8(const wchar_t* w) {
  if (w == nullptr || *w == L'\0') return std::string();
  int n = ::WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
  std::string s(n > 0 ? n - 1 : 0, '\0');
  if (n > 1) ::WideCharToMultiByte(CP_UTF8, 0, w, -1, s.data(), n, nullptr, nullptr);
  return s;
}

std::string Lower(std::string s) {
  std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return s;
}

const EncodableValue* Arg(const EncodableMap& args, const char* key) {
  auto it = args.find(EncodableValue(std::string(key)));
  return it == args.end() ? nullptr : &it->second;
}

std::string StringArg(const EncodableMap& args, const char* key) {
  const EncodableValue* v = Arg(args, key);
  if (v == nullptr) return std::string();
  if (const auto* s = std::get_if<std::string>(v)) return *s;
  return std::string();
}

int IntArg(const EncodableMap& args, const char* key, int fallback) {
  const EncodableValue* v = Arg(args, key);
  if (v == nullptr) return fallback;
  if (const auto* i = std::get_if<int32_t>(v)) return *i;
  if (const auto* l = std::get_if<int64_t>(v)) return static_cast<int>(*l);
  return fallback;
}

std::vector<uint8_t> BytesArg(const EncodableMap& args, const char* key) {
  const EncodableValue* v = Arg(args, key);
  if (v == nullptr) return {};
  if (const auto* b = std::get_if<std::vector<uint8_t>>(v)) return *b;
  return {};
}

// Names that look like a receipt printer, so they are listed first.
bool LooksLikeReceiptPrinter(const std::string& name) {
  const std::string n = Lower(name);
  for (const char* hint : {"pos", "receipt", "thermal", "tm-", "tm ", "xp-", "rp", "80mm", "58mm", "80 mm", "58 mm",
                           "esc", "star ", "bixolon", "citizen", "rongta", "xprinter", "gprinter", "generic / text"}) {
    if (n.find(hint) != std::string::npos) return true;
  }
  return false;
}

// The printers installed in Windows (this computer's and shared ones it is connected to), the default first.
EncodableList ListWindowsPrinters() {
  EncodableList out;
  DWORD needed = 0, count = 0;
  const DWORD flags = PRINTER_ENUM_LOCAL | PRINTER_ENUM_CONNECTIONS;
  ::EnumPrintersW(flags, nullptr, 4, nullptr, 0, &needed, &count);
  if (needed == 0) return out;
  std::vector<BYTE> buffer(needed);
  if (!::EnumPrintersW(flags, nullptr, 4, buffer.data(), needed, &needed, &count)) return out;

  std::wstring default_name;
  DWORD size = 0;
  ::GetDefaultPrinterW(nullptr, &size);
  if (size > 0) {
    default_name.resize(size);
    if (::GetDefaultPrinterW(default_name.data(), &size)) {
      default_name.resize(size > 0 ? size - 1 : 0);
    } else {
      default_name.clear();
    }
  }

  const auto* printers = reinterpret_cast<const PRINTER_INFO_4W*>(buffer.data());
  for (DWORD i = 0; i < count; i++) {
    const std::string name = Utf8(printers[i].pPrinterName);
    if (name.empty()) continue;
    EncodableMap p;
    p[EncodableValue("id")] = EncodableValue(name);
    p[EncodableValue("name")] = EncodableValue(name);
    p[EncodableValue("likely")] = EncodableValue(LooksLikeReceiptPrinter(name));
    p[EncodableValue("isDefault")] = EncodableValue(!default_name.empty() && default_name == printers[i].pPrinterName);
    if (!default_name.empty() && default_name == printers[i].pPrinterName) {
      out.insert(out.begin(), EncodableValue(p));
    } else {
      out.push_back(EncodableValue(p));
    }
  }
  return out;
}

// Sends the bytes as they are ("RAW") through the printer's Windows driver. Returns an error a cashier can act on.
std::string PrintToWindowsPrinter(const std::string& printer, const std::vector<uint8_t>& data) {
  if (printer.empty()) return "Choose the printer in This device > Receipt printer";
  std::wstring name = Wide(printer);
  HANDLE handle = nullptr;
  if (!::OpenPrinterW(name.data(), &handle, nullptr)) {
    return "Windows can't find the printer \"" + printer + "\". Check it is installed and switched on.";
  }
  DOC_INFO_1W doc = {};
  wchar_t doc_name[] = L"RxPos Pro receipt";
  wchar_t raw[] = L"RAW";
  doc.pDocName = doc_name;
  doc.pDatatype = raw;
  std::string error;
  if (::StartDocPrinterW(handle, 1, reinterpret_cast<LPBYTE>(&doc)) == 0) {
    const DWORD code = ::GetLastError();
    error = code == ERROR_INVALID_DATATYPE
                ? "This printer's Windows driver won't take receipt printer codes. Install the printer maker's "
                  "driver, or the \"Generic / Text Only\" driver, for this printer."
                : "The printer \"" + printer + "\" didn't accept the receipt (Windows error " + std::to_string(code) + ").";
  } else {
    ::StartPagePrinter(handle);
    DWORD written = 0;
    const BOOL ok = ::WritePrinter(handle, const_cast<uint8_t*>(data.data()), static_cast<DWORD>(data.size()), &written);
    ::EndPagePrinter(handle);
    ::EndDocPrinter(handle);
    if (!ok || written != data.size()) {
      error = "The printer \"" + printer + "\" didn't take the whole receipt. Check it is switched on and has paper.";
    }
  }
  ::ClosePrinter(handle);
  return error;
}

// Sends the bytes to a network receipt printer (usually port 9100), waiting at most a few seconds.
std::string PrintToNetworkPrinter(const std::string& host, int port, const std::vector<uint8_t>& data) {
  if (host.empty()) return "Set the printer's IP address in This device > Receipt printer";
  static std::once_flag started;
  std::call_once(started, [] {
    WSADATA wsa;
    ::WSAStartup(MAKEWORD(2, 2), &wsa);
  });
  const std::string where = host + ":" + std::to_string(port);
  addrinfo hints = {};
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_protocol = IPPROTO_TCP;
  addrinfo* found = nullptr;
  if (::getaddrinfo(host.c_str(), std::to_string(port).c_str(), &hints, &found) != 0 || found == nullptr) {
    return "Can't find the printer at " + host + ". Check the IP address.";
  }
  std::string error = "The printer at " + where + " didn't answer. Check it is switched on and on the same network.";
  for (addrinfo* a = found; a != nullptr; a = a->ai_next) {
    SOCKET s = ::socket(a->ai_family, a->ai_socktype, a->ai_protocol);
    if (s == INVALID_SOCKET) continue;
    u_long nonblocking = 1;
    ::ioctlsocket(s, FIONBIO, &nonblocking);
    ::connect(s, a->ai_addr, static_cast<int>(a->ai_addrlen));
    fd_set writable, failed;
    FD_ZERO(&writable);
    FD_ZERO(&failed);
    FD_SET(s, &writable);
    FD_SET(s, &failed);
    timeval wait = {5, 0};
    const int ready = ::select(0, nullptr, &writable, &failed, &wait);
    if (ready <= 0 || FD_ISSET(s, &failed) || !FD_ISSET(s, &writable)) {
      ::closesocket(s);
      continue;
    }
    nonblocking = 0;
    ::ioctlsocket(s, FIONBIO, &nonblocking);
    DWORD timeout_ms = 10000;
    ::setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, reinterpret_cast<const char*>(&timeout_ms), sizeof(timeout_ms));
    size_t sent = 0;
    while (sent < data.size()) {
      const int n = ::send(s, reinterpret_cast<const char*>(data.data()) + sent, static_cast<int>(data.size() - sent), 0);
      if (n <= 0) break;
      sent += static_cast<size_t>(n);
    }
    ::shutdown(s, SD_SEND);
    ::closesocket(s);
    error = sent == data.size() ? std::string()
                                : "The printer at " + where + " stopped taking the receipt. Check it has paper.";
    break;
  }
  ::freeaddrinfo(found);
  return error;
}

}  // namespace

ReceiptPrinter::ReceiptPrinter(flutter::BinaryMessenger* messenger, HWND window) : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "rxpos/printer", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) { Handle(call, std::move(result)); });
}

ReceiptPrinter::~ReceiptPrinter() {
  if (channel_) channel_->SetMethodCallHandler(nullptr);
}

void ReceiptPrinter::Handle(const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<Result> result) {
  const auto* args = std::get_if<EncodableMap>(call.arguments());
  const EncodableMap empty;
  const EncodableMap& a = args != nullptr ? *args : empty;

  if (call.method_name() == "list") {
    if (StringArg(a, "kind") == "windows") {
      result->Success(EncodableValue(ListWindowsPrinters()));
    } else {
      result->Success(EncodableValue(EncodableList()));
    }
    return;
  }

  if (call.method_name() != "print") {
    result->NotImplemented();
    return;
  }

  const std::string mode = StringArg(a, "mode");
  if (mode != "windows" && mode != "network") {
    result->Error("print", "This computer can print to a Windows printer or a network printer");
    return;
  }
  auto job = new PrintJob{std::move(result), std::string()};
  const std::string printer = StringArg(a, "printer");
  const std::string host = StringArg(a, "host");
  const int port = IntArg(a, "port", 9100);
  std::vector<uint8_t> data = BytesArg(a, "data");
  HWND window = window_;
  std::thread([job, mode, printer, host, port, data = std::move(data), window]() {
    {
      std::lock_guard<std::mutex> lock(print_mutex);
      job->error = data.empty() ? std::string("Nothing to print")
                   : mode == "windows" ? PrintToWindowsPrinter(printer, data)
                                       : PrintToNetworkPrinter(host, port, data);
    }
    // Answer on the UI thread. If the window is already gone, the app is closing and nobody waits for the answer.
    if (!::PostMessageW(window, kPrintDoneMessage, 0, reinterpret_cast<LPARAM>(job))) {
      static_cast<void>(job->result.release());  // left unanswered on purpose: the app is closing
      delete job;
    }
  }).detach();
}

bool ReceiptPrinter::OnMessage(UINT message, WPARAM, LPARAM lparam) {
  if (message != kPrintDoneMessage) return false;
  std::unique_ptr<PrintJob> job(reinterpret_cast<PrintJob*>(lparam));
  if (job && job->result) {
    if (job->error.empty()) {
      job->result->Success();
    } else {
      job->result->Error("print", job->error);
    }
  }
  return true;
}
