// RxPOS 1.21 to 1.43 rules (src/*.ts of DeeJayKyle/rxpos) run on fixed, fictional cases; the answers go to
// test/parity/react_143_expected.json, and test/parity/react_143_test.dart checks RxPos Pro gives the same answers.
//   node --experimental-strip-types tool/parity/react_cases_143.mjs <rxpos checkout> [answers file]
// Node runs the TypeScript rules as they are (no build, nothing to install). CI runs it against RXPOS_REF and fails
// when the saved answers differ, so a change in RxPOS shows up here.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(process.argv[2] || path.join(here, '..', '..', '..', 'rxpos'));
const target = process.argv[3] || path.join(here, '..', '..', 'test', 'parity', 'react_143_expected.json');
const load = async (m) => import(pathToFileURL(path.join(root, 'src', m + '.ts')).href);
const access = await load('access');
const landing = await load('landing');

const cases = [];
const run = (fn, args, f) => {
  try { cases.push({ fn, args, out: f() }); } catch (e) { cases.push({ fn, args, error: String(e.message || e) }); }
};
const sorted = (set) => [...set].sort();

// roles (1.32 to 1.41): a role saved before the new switches, at each version, built-in and the pharmacy's own
const roles = [
  { id: 'manager', permissions: ['pos.sell', 'reports', 'stock.adjust'] },
  { id: 'pharmacist', permissions: ['pos.sell', 'medicines.manage', 'sales.edit', 'reports'] },
  { id: 'dispenser', permissions: ['pos.sell', 'stock.count'] },
  { id: 'dispenser', permissions: ['pos.sell', 'stock.count'], permsVersion: 2 },
  { id: 'dispenser', permissions: ['pos.sell', 'dashboard'], permsVersion: 3 },
  { id: 'cashier', permissions: ['pos.sell', 'shifts'] },
  { id: 'front-desk', permissions: ['pos.sell', 'medicines.manage', 'shifts.all'] },
  { id: 'night', permissions: ['pos.sell'] },
  { id: 'night', permissions: ['pos.sell'], permsVersion: 2 },
  { id: 'night', permissions: ['pos.sell', 'dashboard'], permsVersion: 2 },
  { id: 'store', permissions: ['inventory.view', 'shifts.all'], permsVersion: 3 },
  { id: 'store', permissions: ['inventory.view'], permsVersion: 4 },
];
for (const r of roles) run('upgradeRole', [r], () => sorted(access.upgradeRole(r).permissions));
for (const id of ['admin', 'manager', 'pharmacist', 'dispenser', 'cashier', 'nobody']) run('permissionsOf', [[], id], () => sorted(access.permissionsOf({ roles: [] }, id)));
const own = [{ id: 'cashier', permissions: ['pos.sell', 'pos.discount'], permsVersion: 4 }, { id: 'night', permissions: ['pos.sell', 'approve'] }];
for (const id of ['cashier', 'night', 'pharmacist']) run('permissionsOf', [own, id], () => sorted(access.permissionsOf({ roles: own }, id)));
for (const id of ['admin', 'manager', 'pharmacist', 'night', 'cashier']) run('canApprove', [own, id], () => access.canApprove({ roles: own }, { role: id }));
run('allPermissions', [], () => access.ALL_PERMISSIONS);
run('defaultRoles', [], () => access.DEFAULT_ROLES.map((r) => [r.id, r.name, [...r.permissions].sort()]));

// landing
const sets = [['pos.sell'], ['pos.sell', 'dashboard'], ['pos.sell', 'dashboard', 'reports'], ['pos.sell', 'dashboard', 'approve'], ['dashboard'], []];
for (const role of ['admin', 'manager', 'pharmacist', 'cashier', 'front-desk']) for (const p of sets) run('homeFor', [role, p], () => landing.homeFor(role, (x) => p.includes(x)));

fs.writeFileSync(target, JSON.stringify({ source: 'DeeJayKyle/rxpos src/*.ts', cases }, null, 1) + '\n');
console.log(`${cases.length} cases → ${path.relative(process.cwd(), target)}`);
