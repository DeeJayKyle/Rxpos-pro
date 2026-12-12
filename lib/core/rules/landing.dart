// Role-based landing (src/landing.js): people who sell and don't see reports (the built-in pharmacist, dispenser and
// cashier roles, or a custom role like them) land on the till after signing in; administrators and managers on the
// dashboard.
const _tillRoles = {'pharmacist', 'dispenser', 'cashier'};

/// The page a person lands on after signing in. [can]: does their role have this permission? Roles review (30 Nov
/// 2026): it follows the switches: no "See the Dashboard" → the till; "Approve with my PIN" (the managers' switch) → the
/// dashboard. The built-in till roles' names are only a tie-break for the rest (src/landing.ts).
String homeFor(String role, bool Function(String) can) {
  if (!can('pos.sell')) return '/';
  if (!can('dashboard')) return '/pos';
  if (role == 'admin' || can('approve')) return '/';
  if (_tillRoles.contains(role)) return '/pos';
  return can('reports') ? '/' : '/pos';
}
