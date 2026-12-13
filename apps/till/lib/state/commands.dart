import '../core/money.dart';
import 'cart.dart';

/// What a typed till command asks for besides changing the sale.
enum CommandAction { hold, pay }

class CommandResult {
  const CommandResult(this.message, {this.cart, this.action, this.ok = true});
  final String message;
  final Cart? cart; // the sale after the command, when it changed
  final CommandAction? action;
  final bool ok;
}

const commandHelp = '+qty 2 · -qty 2 · qty 2 5 · void 2 · disc 2 10 · disc 5 · hold · pay';

/// Runs one typed command on [cart]. Lines count from 1. Returns null when the text is not a command at all,
/// so the till searches medicines with it instead.
CommandResult? runCommand(String typed, Cart cart, {required int maxPct}) {
  final words = typed.trim().toLowerCase().split(RegExp(r'\s+'));
  if (words.isEmpty || words.first.isEmpty) return null;
  final verb = words.first;
  const verbs = {'+qty', '-qty', 'qty', 'void', 'disc', 'hold', 'pay', 'checkout', 'charge'};
  if (!verbs.contains(verb)) return null;
  final nums = <int>[];
  for (final w in words.skip(1)) {
    final n = int.tryParse(w);
    if (n == null || n < 0) return const CommandResult('Not a command. Try $commandHelp', ok: false);
    nums.add(n);
  }
  CommandResult bad() => const CommandResult('Not a command. Try $commandHelp', ok: false);
  CommandResult? noLine(int n) => n < 1 || n > cart.lines.length ? CommandResult('There is no line $n', ok: false) : null;

  switch (verb) {
    case 'hold':
      if (nums.isNotEmpty) return bad();
      if (cart.isEmpty) return const CommandResult('Nothing to hold: the sale is empty', ok: false);
      return const CommandResult('Holding the sale', action: CommandAction.hold);
    case 'pay' || 'checkout' || 'charge':
      if (nums.isNotEmpty) return bad();
      if (cart.isEmpty) return const CommandResult('Nothing to pay for: the sale is empty', ok: false);
      return const CommandResult('Taking payment', action: CommandAction.pay);
    case '+qty' || '-qty':
      if (nums.isEmpty || nums.length > 2) return bad();
      final missing = noLine(nums[0]);
      if (missing != null) return missing;
      final i = nums[0] - 1;
      final k = nums.length == 2 ? nums[1] : 1;
      if (k == 0) return bad();
      final q = cart.lines[i].qty + (verb == '+qty' ? k : -k);
      final next = cart.setQty(i, q);
      return CommandResult(q <= 0 ? 'Removed ${cart.lines[i].name}' : 'Done', cart: next);
    case 'qty':
      if (nums.length != 2) return bad();
      final missing = noLine(nums[0]);
      if (missing != null) return missing;
      final i = nums[0] - 1;
      return CommandResult(nums[1] == 0 ? 'Removed ${cart.lines[i].name}' : 'Done', cart: cart.setQty(i, nums[1]));
    case 'void':
      if (nums.length != 1) return bad();
      final missing = noLine(nums[0]);
      if (missing != null) return missing;
      return CommandResult('Removed ${cart.lines[nums[0] - 1].name}', cart: cart.remove(nums[0] - 1));
    case 'disc':
      if (nums.length == 2) {
        final missing = noLine(nums[0]);
        if (missing != null) return missing;
        if (nums[1] > maxPct) return CommandResult('Your role can give up to $maxPct% off', ok: false);
        return CommandResult('Done', cart: cart.setPctOff(nums[0] - 1, nums[1]));
      }
      if (nums.length == 1) {
        if (cart.isEmpty) return const CommandResult('The sale is empty', ok: false);
        if (nums[0] > maxPct) return CommandResult('Your role can give up to $maxPct% off', ok: false);
        final base = Cart(lines: cart.lines, priceList: cart.priceList).figures.total;
        return CommandResult('Done', cart: cart.withSaleDiscount(percentOf(base, nums[0])));
      }
      return bad();
  }
  return bad();
}
