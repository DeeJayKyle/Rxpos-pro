/// Help for one page, opened from the ? beside its title: a few steps, and the questions from Get help that
/// belong to it (by [Faq.id]). Pages not listed here show their one-line description and a way to all help.
class PageHelp {
  const PageHelp(this.steps, {this.faqs = const []});
  final List<String> steps;
  final List<String> faqs;
}

const pageHelp = <String, PageHelp>{
  'sell.till': PageHelp([
    'Scan a barcode, or type part of a name and press Enter to add one. Type a number and Enter to change how many.',
    'Alt+H holds the sale, Alt+C picks a client, Alt+D gives a discount, Alt+I bills an insurer.',
    'F9 or Ctrl+Enter charges. Choose how the client pays, type what was handed over, and press Enter.',
    'Esc clears the sale after asking. Ctrl+L locks the till; the sale stays.',
  ], faqs: ['sell', 'hold', 'receipt', 'drawer', 'lock']),
  'sell.held': PageHelp([
    'Sales held with Alt+H wait here, even after the app is closed.',
    'Open one to carry on with it on the till, or remove it if the client left.',
  ], faqs: ['hold']),
  'sell.returns': PageHelp([
    'Find the receipt by its number, by scanning its QR code, or from the list.',
    'Tick what comes back and how many. The medicines go back into the same batches.',
    'The money goes back the way it was paid. A large refund needs a manager\'s approval.',
  ], faqs: ['refund']),
  'sell.quotes': PageHelp([
    'Make a proforma on the till with F10; it is kept here with its number.',
    'Open one to turn it into a sale at today\'s prices, or print it again.',
    'The page icon makes an A4 proforma with its "Valid until" date, to print or send.',
  ]),
  'sales.history': PageHelp([
    'Every sale, newest first. Pick a period at the top, or search by number, customer or medicine.',
    'Click a sale to see its lines and payments, reprint it or take a return.',
  ]),
  'sales.customers': PageHelp([
    'Named customers, what they owe and what they bought.',
    'Selling on credit needs a customer picked on the sale (F3). Take payments here and print statements.',
    'The four boxes under a customer show what they owe by age. "A4 statement" makes the statement to print or send.',
  ]),
  'stock.medicines': PageHelp([
    'Every medicine with its stock, prices and reorder level. Search, or use the chips to narrow the list.',
    'Click a medicine to change its prices, barcode, shelf or reorder level; right-click for more.',
    'Stock goes up only through deliveries, returns and counts, so every change is in the audit log.',
  ], faqs: ['stock']),
  'stock.receive': PageHelp([
    'Pick the supplier, then scan or search each medicine.',
    'Type the batch number, expiry, quantity and the cost of each line.',
    'Check the totals against the supplier\'s invoice, then save. The stock goes up at once.',
  ], faqs: ['delivery']),
  'stock.count': PageHelp([
    'Count one shelf or one medicine at a time; selling can go on.',
    'A manager looks over the shortages and extras, then posts the count.',
  ], faqs: ['stock']),
  'stock.reorder': PageHelp([
    'What to order, worked out from how fast each medicine sells and the stock left.',
    'Make a purchase order from it, or print or save it as a PDF for the supplier.',
  ]),
  'stock.orders': PageHelp([
    'Orders to suppliers. Mark one sent, then receive the delivery against it.',
  ]),
  'stock.expiry': PageHelp([
    'Batches that have expired or will soon. Sell them first, return them to the supplier, or write them off with a reason.',
  ], faqs: ['expiry']),
  'stock.labels': PageHelp([
    'Pick medicines and print price and barcode labels on a label printer or A4 sheets.',
  ]),
  'money.shifts': PageHelp([
    'Open a shift with the float in the drawer before selling.',
    'Close it by counting the cash: RxPos Pro shows what was expected against what you counted.',
    'At the end of the day, close the day once every shift is closed. It goes in five steps: the cash counts, mobile '
        'money against the statement, card against the machine, the differences with a note, then the close.',
    'To match mobile money, save the day\'s statement from the MoMo or Airtel portal as CSV and load it in step 2.',
    'When closing a shift, a note for the next person is shown to them once when they sign in.',
  ], faqs: ['shift']),
  'reports.health': PageHelp([
    'Not selling: medicines in stock with no sale for 60, 90 or 180 days, and the money tied up in them.',
    'Margin watch: today\'s price against the cost of the last delivery. Pick the lowest margin you accept.',
    'ABC groups: A brings the first 80% of sales, B the next 15%, C the rest. Keep the A group in stock.',
    'Supplier prices: what each delivery cost a unit, and the supplier who charged the least. Click a medicine to open it.',
  ]),
  'reports.busy': PageHelp([
    'Each square is one hour of one weekday: the darker, the more was sold. Point at a square for its figures.',
    'Use it to plan who works when, and when to restock the shelves.',
  ]),
  'reports.safety': PageHelp([
    'One day\'s voids, discounts over a set percent, refunds, and shifts whose drawer did not count right. It opens on yesterday.',
    'Click a line with a receipt to open the sale. The bell tells the owner when yesterday had something to look at.',
  ]),
  'reports.audit': PageHelp([
    'Who did what and when, one day at a time. Narrow it by person or kind of action; the flag marks risky actions such as voids, '
        'refunds, price changes, stock adjustments and wrong PINs.',
  ]),
  'checks.losses': PageHelp([
    'Stock taken off by hand, by counts and as expired, and stock found, at the cost of its batch. Returns to suppliers, '
        'transfers and unit changes are not losses and are left out.',
    'Shrinkage is the net loss as a share of what the stock sold cost: most pharmacies keep it under 2%. Save the lines as CSV.',
    'The loss watch warns the owner when a day\'s loss passes the limit in Settings, or when one person makes ten or more '
        'adjustments within an hour.',
  ]),
  'team.board': PageHelp([
    'Each person\'s sales for the month, best first. Only the owner sees this page.',
    'Use the arrows to go back a month. Voided sales do not count toward a total and show on the right.',
  ]),
  'money.expenses': PageHelp([
    'Money paid out for the pharmacy: rent, power, transport. Each one says how it was paid.',
    'Cash paid out of the drawer during a shift counts against that shift.',
  ]),
  'money.debts': PageHelp([
    'Who owes the pharmacy (debtors) and whom the pharmacy owes (creditors), oldest first.',
    'Click a name to take or make a payment.',
  ]),
  'reports.dashboard': PageHelp([
    'Today at a glance: sales, profit, what needs attention.',
    'Every figure opens the report behind it.',
  ]),
  'reports.sales': PageHelp([
    'Sales, returns and profit for the period you pick, with the change against the days just before.',
    'Save it as a PDF from the top right.',
  ], faqs: ['statements']),
  'settings.people': PageHelp([
    'The pharmacy\'s name and branch, the people who use RxPos Pro, and what each role may do.',
    'Set or reset a person\'s PIN here. Turning someone off keeps their history.',
  ], faqs: ['pin']),
  'settings.tills': PageHelp([
    'Choose how this computer prints, then press Print a test page.',
    'The cash drawer opens through the receipt printer: test it with Open the drawer.',
  ], faqs: ['receipt', 'drawer']),
  'settings.home': PageHelp([
    'The Quick switches save at once, for every till: printing receipts, blind cash-up and opening a shift first.',
    'Each group below opens the page that holds those settings, laid out as on every till.',
  ]),
  'settings.receipt': PageHelp([
    'What every receipt shows, with a preview to scale on the right.',
    'Which ways of paying the till takes, and the opening hours for the client screen.',
  ]),
  'settings.cloud': PageHelp([
    'Backups are made every day on this computer. Choose a second folder on a flash disk to keep a copy away from it.',
  ], faqs: ['backup', 'offline']),
};
