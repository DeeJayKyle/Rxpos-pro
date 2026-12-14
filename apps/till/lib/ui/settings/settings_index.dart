/// Every setting the search palette (Ctrl+K) can jump to. [label] is the exact text of the setting's row or
/// section, so the page can scroll to it and make it glow; [words] are other words people may type for it.
class SettingEntry {
  const SettingEntry(this.label, this.pageId, this.where, [this.words = '']);
  final String label;
  final String pageId;
  final String where; // the page and section, shown under the label
  final String words;

  bool matches(String typed) {
    final hay = '$label $where $words'.toLowerCase();
    return typed.toLowerCase().split(RegExp(r'\s+')).where((w) => w.length > 1).every(hay.contains);
  }
}

const settingsIndex = <SettingEntry>[
  // Settings home: RxPOS's Quick switches
  SettingEntry('Print receipts automatically', 'settings.home', 'Settings · Quick switches', 'auto print after each sale'),
  SettingEntry('Blind cash-up', 'settings.home', 'Settings · Quick switches', 'count cash before total shift close'),
  SettingEntry('Open a shift before selling', 'settings.home', 'Settings · Quick switches', 'float shift required'),
  // Branches, users and roles
  SettingEntry('Pharmacy name', 'settings.people', 'Branches, users and roles · Pharmacy', 'business shop title'),
  SettingEntry('Lock the till when nobody uses it', 'settings.people', 'Branches, users and roles · Pharmacy', 'idle auto lock timeout minutes'),
  SettingEntry('Staff', 'settings.people', 'Branches, users and roles', 'people users cashier pharmacist add person pin'),
  SettingEntry('What each role may do', 'settings.people', 'Branches, users and roles', 'permissions rights access'),
  // Tills and printers
  SettingEntry('How this PC prints', 'settings.tills', 'This Device & Updates · Receipt printer', 'printer usb network windows'),
  SettingEntry('Printer', 'settings.tills', 'This Device & Updates · Receipt printer', 'receipt printer driver'),
  SettingEntry('Paper width', 'settings.tills', 'This Device & Updates · Receipt printer', '58 80 mm roll'),
  SettingEntry('Cut the paper after each receipt', 'settings.tills', 'This Device & Updates · Receipt printer', 'cutter'),
  SettingEntry('Copies of each receipt', 'settings.tills', 'This Device & Updates · Receipt printer', 'duplicate'),
  SettingEntry('Print a receipt for every sale', 'settings.tills', 'This Device & Updates · At the till'),
  SettingEntry('Sounds when scanning', 'settings.tills', 'This Device & Updates · At the till', 'beep scanner noise sound tone'),
  SettingEntry('Touch screen', 'settings.tills', 'This Device & Updates · At the till', 'touch finger tablet bigger buttons number pad keypad'),
  SettingEntry('Open the cash drawer when cash is taken', 'settings.tills', 'This Device & Updates · At the till', 'drawer kick'),
  SettingEntry('Quick cash amounts', 'settings.tills', 'This Device & Updates · At the till', 'pay buttons notes'),
  SettingEntry('Client screen', 'settings.tills', 'This Device & Updates', 'customer display second screen monitor test'),
  SettingEntry('Till code', 'settings.tills', 'This Device & Updates · This till', 'number prefix'),
  // Receipt, tax and payments
  SettingEntry('Address', 'settings.receipt', 'Receipt, tax and payments · On every receipt', 'location plot'),
  SettingEntry('Phone', 'settings.receipt', 'Receipt, tax and payments · On every receipt', 'telephone contact'),
  SettingEntry('TIN', 'settings.receipt', 'Receipt, tax and payments · On every receipt', 'ura tax number'),
  SettingEntry('Message at the bottom', 'settings.receipt', 'Receipt, tax and payments · On every receipt', 'footer thank you'),
  SettingEntry('Pay by bank', 'settings.receipt', 'Receipt, tax and payments · On A4 papers', 'bank account invoice a4'),
  SettingEntry('Pay by mobile money', 'settings.receipt', 'Receipt, tax and payments · On A4 papers', 'momo airtel mtn merchant invoice'),
  SettingEntry('Proforma terms', 'settings.receipt', 'Receipt, tax and payments · On A4 papers', 'quote proforma valid terms'),
  SettingEntry('Logo', 'settings.receipt', 'Receipt, tax and payments · On every receipt', 'picture image brand'),
  SettingEntry('QR code with the sale number at the foot, for returns', 'settings.receipt', 'Receipt, tax and payments · On every receipt', 'barcode'),
  SettingEntry('Opening hours', 'settings.receipt', 'Receipt, tax and payments · Client screen', 'customer display open close time'),
  SettingEntry('Payments the till takes', 'settings.receipt', 'Receipt, tax and payments', 'mobile money card credit cheque methods'),
  SettingEntry('VAT', 'settings.receipt', 'Receipt, tax and payments', 'tax'),
  // Cloud and backups
  SettingEntry('Cloud address', 'settings.cloud', 'Cloud and backups', 'sync server'),
  SettingEntry('Backups', 'settings.cloud', 'Cloud and backups', 'backup copy restore'),
  SettingEntry('Folder', 'settings.cloud', 'Cloud and backups · Backups', 'flash disk drive backup folder'),
  // Look and colours, modules
  SettingEntry('Light or dark', 'settings.look', 'Look and colours · On this computer', 'dark mode night theme hours evening'),
  SettingEntry('Look and colours', 'settings.look', 'Settings', 'theme dark light colour color text size'),
  SettingEntry('Modules on or off', 'settings.modules', 'Settings', 'features turn off hide pages'),
];
