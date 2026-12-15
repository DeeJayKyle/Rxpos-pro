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
  // Users & Roles
  SettingEntry('Pharmacy name', 'settings.people', 'Users & Roles · Pharmacy', 'business shop title'),
  SettingEntry('Lock the till when nobody uses it', 'settings.people', 'Users & Roles · Pharmacy', 'idle auto lock timeout minutes'),
  SettingEntry('Staff', 'settings.people', 'Users & Roles', 'people users cashier pharmacist add person pin'),
  SettingEntry('What each role may do', 'settings.people', 'Users & Roles', 'permissions rights access'),
  // This Device & Updates
  SettingEntry('How this PC prints', 'settings.tills', 'This Device & Updates · Receipt printer', 'printer usb network windows bluetooth tablet'),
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
  // Receipts & payments
  SettingEntry('Address', 'settings.receipt', 'Receipts & payments · On every receipt', 'location plot'),
  SettingEntry('Phone', 'settings.receipt', 'Receipts & payments · On every receipt', 'telephone contact'),
  SettingEntry('TIN', 'settings.receipt', 'Receipts & payments · On every receipt', 'ura tax number'),
  SettingEntry('Message at the bottom', 'settings.receipt', 'Receipts & payments · On every receipt', 'footer thank you'),
  SettingEntry('Pay by bank', 'settings.receipt', 'Receipts & payments · On A4 papers', 'bank account invoice a4'),
  SettingEntry('Pay by mobile money', 'settings.receipt', 'Receipts & payments · On A4 papers', 'momo airtel mtn merchant invoice'),
  SettingEntry('Proforma terms', 'settings.receipt', 'Receipts & payments · On A4 papers', 'quote proforma valid terms'),
  SettingEntry('Logo', 'settings.receipt', 'Receipts & payments · On every receipt', 'picture image brand'),
  SettingEntry('QR code with the sale number at the foot, for returns', 'settings.receipt', 'Receipts & payments · On every receipt', 'barcode'),
  SettingEntry('Opening hours', 'settings.receipt', 'Receipts & payments · Client screen', 'customer display open close time'),
  SettingEntry('Payments the till takes', 'settings.receipt', 'Receipts & payments', 'mobile money card credit cheque methods names airtel mtn bank'),
  SettingEntry('Client details at the till', 'settings.receipt', 'Receipts & payments · Stock and safety rules', 'walk-in customer required capture off optional'),
  SettingEntry('VAT', 'settings.receipt', 'Receipts & payments', 'tax'),
  SettingEntry('Retail till sells in', 'settings.receipt', 'Receipts & payments · Prices and ordering', 'packs units strips boxes'),
  SettingEntry('Wholesale till sells in', 'settings.receipt', 'Receipts & payments · Prices and ordering', 'packs units boxes'),
  SettingEntry('Set reorder levels automatically every week from sales', 'settings.receipt', 'Receipts & payments · Prices and ordering', 'reorder level safety stock auto'),
  SettingEntry('Remind when no delivery is recorded for, days', 'settings.receipt', 'Receipts & payments · Prices and ordering', 'delivery gap purchases reminder'),
  SettingEntry('Staff commission on sales, %', 'settings.receipt', 'Receipts & payments · Prices and ordering', 'commission pay staff bonus'),
  SettingEntry('VAT standard rate, %', 'settings.receipt', 'Receipts & payments · VAT', 'tax rate 18 registered'),
  SettingEntry('Medicines not classified yet', 'settings.receipt', 'Receipts & payments · VAT', 'tax category exempt zero rated standard default'),
  // Cloud & Backups
  SettingEntry('Cloud address', 'settings.cloud', 'Cloud & Backups', 'sync server'),
  SettingEntry('Backups', 'settings.cloud', 'Cloud & Backups', 'backup copy restore'),
  SettingEntry('Folder', 'settings.cloud', 'Cloud & Backups · Backups', 'flash disk drive backup folder'),
  // Look and colours, modules
  SettingEntry('Light or dark', 'settings.look', 'Look · On this computer', 'dark mode night theme hours evening'),
  SettingEntry('Look', 'settings.look', 'Settings', 'look and colours theme dark light colour color text size'),
  SettingEntry('Modules', 'settings.modules', 'Settings', 'features turn off hide pages'),
];
