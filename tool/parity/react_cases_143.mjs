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
const packs = await load('packs');
const tenders = await load('tenders');
const cashmoves = await load('cashmoves');
const tax = await load('tax');
const returns = await load('returns');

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

// selling units (1.22)
const med = (o) => ({ id: 'm1', name: 'Amoxil 500', unit: 'Tablet', price: 500, wholesale: 400, cost: 250, reorder: 30, stock: 200,
  packs: [{ name: 'Strip', size: 10, price: 4500 }, { name: 'Box', size: 100, price: 40000, wholesale: 35000 }], ...o });
const meds = [med({}), med({ sellAs: 'Strip' }), med({ sellAs: '' }), med({ sellAs: 'Box', stock: 50 }), med({ loose: false }), med({ loose: false, stock: 5 }),
  med({ loose: false, sellAs: 'Box', stock: 30 }), med({ packs: [] }), med({ packs: [{ name: 'Strip', size: 14 }] }), med({ packs: [{ name: 'Strip', size: 7 }] }), med({ sellAs: 'Gone' })];
const sets2 = [{}, { sellUnitRetail: 'pack' }, { sellUnitWholesale: 'unit' }];
for (const p of meds) {
  run('soldLoose', [p], () => packs.soldLoose(p));
  for (const st of sets2) for (const w of [false, true]) run('startPack', [p, st, w], () => packs.startPack(p, st, w)?.name ?? null);
  run('unitPresets', [p], () => packs.unitPresets(p).map((x) => [x.name, x.size === '' ? null : x.size, x.note || '']));
}
const changed = med({ unitChanges: [{ at: '2026-11-20T10:00:00.000Z', factor: 10 }, { at: '2026-11-25T10:00:00.000Z', factor: 2 }] });
for (const d of ['2026-11-01', '2026-11-20T10:00:00.000Z', '2026-11-22', '2026-11-26', '', null]) {
  run('unitScaleAt', [changed, d], () => packs.unitScaleAt(changed, d));
  run('unitChangedSince', [changed, d], () => packs.unitChangedSince(changed, d));
}
const boxMed = { id: 'm2', name: 'Panadol', unit: 'Box', price: 15000, wholesale: 12000, cost: 9000, reorder: 5, sellAs: '', packs: [{ name: 'Carton', size: 10, price: 140000 }] };
const lots = [{ branchId: 'main', batchId: 'b1', qty: 4 }, { branchId: 'b2', batchId: null, qty: 1 }, { branchId: 'main', batchId: 'b3', qty: 0 }];
const bts = [{ id: 'b1', productId: 'm2', cost: 9000 }, { id: 'b3', productId: 'm2', cost: 8500 }, { id: 'x', productId: 'other', cost: 1 }];
for (const [to, factor, dec] of [['Tablet', 100, 0], ['Strip', 10, 2], ['Box', 10, 0], ['Tablet', 1, 0], ['', 10, 0], ['Tablet', 2.5, 0]])
  run('unitChange', [boxMed, to, factor, lots, bts, dec], () => { const r = packs.unitChange(boxMed, { to, factor, lots, batches: bts, at: '2026-12-01T09:00:00.000Z', by: 'Ann', decimals: dec }); return { product: r.product, moves: r.moves, batches: r.batches }; });
run('unitChange', [med({}), 'Half tablet', 2, [], [], 0], () => { const r = packs.unitChange(med({}), { to: 'Half tablet', factor: 2, at: '2026-12-01T09:00:00.000Z', decimals: 0 }); return { product: r.product, moves: r.moves, batches: r.batches }; });

// split payments (1.25)
const sales = [
  { total: 10000, paid: 10000, payment: 'Cash' },
  { total: 10000, paid: 4000, payment: 'Credit' },
  { total: 10000, paid: 10000, payment: 'MTN MoMo', bankId: 'bk1' },
  { total: 10000 },
  { total: 0, paid: 0, payment: 'Cash' },
  { total: 12000, payment: 'Split', paid: 9000, bankId: 'bk0', payments: [{ method: 'Cash', type: 'cash', amount: 5000 }, { method: 'Card', type: 'other', amount: 4000, bankId: 'bk2' }, { method: 'Credit', type: 'credit', amount: 3000 }] },
  { total: 15000, payment: 'Split', paid: 8000, insurance: { insurer: 'Jubilee' }, payments: [{ method: 'Cash', amount: 5000 }, { method: 'Airtel', type: 'momo', amount: 3000 }] },
  { total: -3000, paid: -3000, payment: 'Cash', returnOf: 's1' },
  { total: -5000, payment: 'Split', returnOf: 's2', paid: -5000, payments: [{ method: 'Cash', type: 'cash', amount: -2000 }, { method: 'Card', type: 'other', amount: -3000 }] },
];
for (const s of sales) {
  run('tendersOf', [s], () => tenders.tendersOf(s));
  run('cashOf', [s], () => tenders.cashOf(s));
  run('totalByMethod', [s], () => tenders.totalByMethod(s));
  run('payLabel', [s], () => tenders.payLabel(s));
  run('paidWith', [s, 'Cash'], () => tenders.paidWith(s, 'Cash'));
  run('isReturn', [s], () => tenders.isReturn(s));
}
run('byMethod', [sales], () => tenders.byMethod(sales));
const splits = [
  [[{ method: 'Cash', type: 'cash', amount: '6000' }, { method: 'Card', type: 'other', amount: 5000, bankId: 'b1' }], 10000, 0],
  [[{ method: 'Cash', type: 'cash', amount: 3000 }, { method: 'Card', type: 'other', amount: 5000 }], 10000, 0],
  [[{ method: 'Cash', type: 'cash', amount: 1000 }, { method: 'Card', type: 'other', amount: 12000 }], 10000, 0],
  [[{ method: 'Cash', type: 'cash', amount: 10000 }], 10000, 0],
  [[{ method: 'Cash', type: 'cash', amount: -1 }, { method: 'Card', type: 'other', amount: 5000 }], 4000, 0],
  [[{ method: 'Cash', type: 'cash', amount: 2000 }, { method: 'Credit', type: 'credit', amount: 8000, bankId: 'x' }], 10000, 0],
  [[{ method: 'Cash', type: 'cash', amount: 2000 }, { method: 'Cash', type: 'cash', amount: 1500 }, { method: 'MoMo', type: 'momo', amount: 7000, ref: 'TX-123' }], 10000, 0],
  [[{ method: 'Cash', type: 'cash', amount: 10.555 }, { method: 'Card', type: 'other', amount: '5.1' }], 15.5, 2],
  [[{ method: 'Cash', type: 'cash', amount: '' }, { method: 'Card', type: 'other', amount: 5000 }, { method: 'MoMo', type: 'momo', amount: 5000 }], 10000, 0],
];
for (const [parts, due, dec] of splits) run('settleSplit', [parts, due, dec], () => tenders.settleSplit(parts, due, dec, (n) => 'UGX ' + n));

// cash in and out of the drawer (1.25)
const dayOfFix = (d) => String(d || '').slice(0, 10);
const cashDb = {
  sales: [
    { id: 's1', cashier: 'Ann', branchId: 'main', date: '2026-12-01T08:10:00Z', total: 10000, paid: 10000, payment: 'Cash' },
    { id: 's2', cashier: 'Ann', date: '2026-12-01T09:00:00Z', total: 12000, payment: 'Split', paid: 9000, payments: [{ method: 'Cash', type: 'cash', amount: 5000 }, { method: 'Card', type: 'other', amount: 4000 }, { method: 'Credit', type: 'credit', amount: 3000 }] },
    { id: 's3', cashier: 'Ann', date: '2026-12-01T09:30:00Z', total: 4000, paid: 4000, payment: 'Cash', status: 'refunded', refundedBy: 'Ann', refundedAt: '2026-12-01T10:00:00Z' },
    { id: 's4', cashier: 'Ann', date: '2026-12-01T11:00:00Z', total: -2000, paid: -2000, payment: 'Cash', returnOf: 's1' },
    { id: 's5', cashier: 'Ben', date: '2026-12-01T11:30:00Z', total: 7000, paid: 7000, payment: 'Cash' },
    { id: 's6', cashier: 'Ann', branchId: 'b2', date: '2026-12-01T11:40:00Z', total: 9000, paid: 9000, payment: 'Cash' },
    { id: 's7', cashier: 'Ann', date: '2026-12-02T08:00:00Z', total: 1000, paid: 1000, payment: 'Cash' },
  ],
  payments: [
    { kind: 'customer', by: 'Ann', date: '2026-12-01', amount: 1500 },
    { kind: 'supplier', by: 'Ann', date: '2026-12-01T10:30:00Z', amount: 800 },
    { kind: 'customer', by: 'Ann', date: '2026-12-01', amount: 999, bankId: 'bank1' },
    { kind: 'insurer', by: 'Ben', date: '2026-12-01', amount: 300, branchId: 'b2' },
  ],
  expenses: [{ recordedBy: 'Ann', date: '2026-12-01', amount: 600 }, { recordedBy: 'Ann', date: '2026-12-01', amount: 50, bankId: 'cash-drawer', branchId: 'b2' }],
  cashMoves: [
    { kind: 'in', amount: 2000, shiftId: 'sh1', user: 'Ann', date: '2026-12-01T08:00:00Z' },
    { kind: 'out', amount: 700, user: 'Ann', branchId: 'main', date: '2026-12-01T10:40:00Z' },
    { kind: 'out', amount: 400, shiftId: 'other', user: 'Ann', date: '2026-12-01T10:41:00Z' },
  ],
};
const shifts = [
  { id: 'sh1', user: 'Ann', openedAt: '2026-12-01T08:00:00Z', float: 20000 },
  { id: 'sh2', user: 'Ann', branchId: 'b2', openedAt: '2026-12-01T08:00:00Z', float: 0 },
  { id: 'sh3', user: 'Ben', openedAt: '2026-12-01T08:00:00Z', float: 5000 },
];
for (const sh of shifts) for (const end of ['2026-12-01T23:59:00Z', '2026-12-01T10:15:00Z']) run('shiftCash', [cashDb, sh, end], () => cashmoves.shiftCash(cashDb, sh, end, dayOfFix));
for (const [b, d] of [['main', '2026-12-01'], [null, '2026-12-01'], ['b2', '2026-12-01'], ['main', '2026-12-02']]) run('dayCash', [cashDb, b, d], () => cashmoves.dayCash(cashDb, b, d, dayOfFix));

// VAT per item (1.38)
const vatLines = [
  [{ price: 1000, qty: 3, taxCategory: 'exempt' }, { price: 2500, qty: 2, taxCategory: 'standard' }, { price: 700, qty: 1, taxCategory: 'zero' }],
  [{ price: 333.33, qty: 3, taxCategory: 'standard' }, { price: 100, qty: 1, discount: 20 }, { price: 50, qty: 2, taxCategory: 'bogus' }],
  [{ price: 999, qty: 1, taxCategory: 'standard' }, { price: 1, qty: 1, taxCategory: 'standard' }],
  [],
];
for (const l of vatLines) for (const [disc, rate, dec] of [[0, 18, 0], [1000, 18, 0], [7, 18, 2], [500, 0, 0]]) run('saleTax', [l, disc, rate, dec], () => tax.saleTax(l, { discount: disc, standardRate: rate, decimals: dec }));
for (const [n, d, dec] of [[[100, 200, 300], 100, 0], [[1, 1, 1], 2, 0], [[0, 0], 5, 0], [[10, 30], 50, 0], [[10.5, 20.25], 3.33, 2]]) run('shareDiscount', [n, d, dec], () => tax.shareDiscount(n, d, dec));
for (const [p, st] of [[{ taxCategory: 'exempt' }, {}], [{}, { defaultTaxCategory: 'zero' }], [{ taxCategory: 'x' }, { defaultTaxCategory: 'y' }], [null, {}]]) run('categoryOf', [p, st], () => tax.categoryOf(p, st));
run('categoryOptions', [18], () => tax.categoryOptions(18));
const vatSales = [
  { subtotal: 10000, discount: 500, tax: 900, total: 10400, taxRate: 18, taxBreakdown: [{ category: 'standard', efris: '01', rate: 18, net: 5000, tax: 900 }, { category: 'exempt', efris: '03', rate: 0, net: 4500, tax: 0 }] },
  { subtotal: 8000, total: 8000, tax: 0 },
  { subtotal: 5000, discount: 0, tax: 900, total: 5900 },
  { taxRate: 0, taxBreakdown: [{ category: 'exempt', efris: '03', rate: 0, net: 3000, tax: 0 }], tax: 0, total: 3000 },
];
for (const sl of vatSales) {
  run('breakdownOf', [sl], () => tax.breakdownOf(sl));
  run('showsVat', [sl], () => tax.showsVat(sl));
  run('receiptVatRows', [sl], () => tax.receiptVatRows(sl, (n) => 'UGX ' + n));
  run('lineMark', [sl, { taxCategory: 'exempt' }], () => tax.lineMark(sl, { taxCategory: 'exempt' }));
}
run('sumBreakdowns', [vatSales], () => tax.sumBreakdowns(vatSales.map((x, i) => [x, i === 2 ? -1 : 1])));
for (const r of [{ category: 'standard', rate: 18 }, { category: 'zero', rate: 0 }, { category: 'exempt', rate: 0 }, { category: null, rate: null }]) run('breakdownLabel', [r], () => tax.breakdownLabel(r));

// part returns (1.25)
const rs = {
  id: 's1', number: 'R-0001', customerId: 'c1', customerName: 'Grace', payment: 'Cash', bankId: 'cash-drawer', type: 'retail',
  items: [
    { id: 'p1', name: 'Amoxil 500', price: 500, qty: 30, pack: { name: 'Strip', size: 10, count: 3, price: 5000 }, alloc: [{ batchId: 'b1', batch: 'A1', expiry: '2027-01-31', qty: 20 }, { batchId: 'b2', batch: 'A2', expiry: '2028-01-31', qty: 10 }] },
    { id: 'p2', name: 'Panadol', price: 200, qty: 5, alloc: [] },
    { id: 'k1', name: 'Malaria kit', price: 3000, qty: 2, kit: { id: 'k1', components: [{ id: 'p3', name: 'Coartem', per: 1, qty: 2, alloc: [{ batchId: 'c1', qty: 2 }] }, { id: 'p2', name: 'Panadol', qty: 4, alloc: [{ batchId: 'x9', qty: 3 }, { batchId: 'x8', qty: 1 }] }] } },
  ],
  subtotal: 22000, discount: 1000, tax: 0, total: 21000, paid: 21000, tendered: 25000,
};
const rsCredit = { ...rs, id: 's2', number: 'R-0002', paid: 6000, payment: 'Credit' };
const rsIns = { ...rs, id: 's3', number: 'R-0003', paid: 2100, insurance: { insurerId: 'i1', insurer: 'Jubilee', scheme: 'Gold', memberNo: 'J1', share: 18900 } };
const rsSplit = { ...rs, id: 's4', number: 'R-0004', payment: 'Split', paid: 18000, tendered: 18000, payments: [{ method: 'Cash', type: 'cash', amount: 10000 }, { method: 'Card', type: 'other', amount: 8000, bankId: 'bk2' }, { method: 'Credit', type: 'credit', amount: 3000 }] };
const rsVat = { ...rs, id: 's5', number: 'R-0005', items: rs.items.map((i, n) => ({ ...i, taxCategory: n === 0 ? 'exempt' : 'standard' })), tax: 1440, total: 22440, paid: 22440, taxRate: 18,
  taxBreakdown: tax.saleTax(rs.items.map((i, n) => ({ ...i, taxCategory: n === 0 ? 'exempt' : 'standard' })), { discount: 1000, standardRate: 18 }).breakdown, rewards: { pointsValue: 0 } };
rsVat.tax = tax.saleTax(rsVat.items, { discount: 1000, standardRate: 18 }).tax; rsVat.total = 21000 + rsVat.tax; rsVat.paid = rsVat.total;
const rsReward = { ...rs, id: 's6', number: 'R-0006', discount: 0, rewards: { pointsValue: 400, voucherValue: 600 } };
const pickSets = [[{ line: 0, qty: 10 }], [{ line: 1, qty: 2 }, { line: 2, qty: 1 }], [{ line: 0, qty: 5 }], [{ line: 1, qty: 9 }], [{ line: 7, qty: 1 }], [], [{ line: 1, qty: -1 }], [{ line: 0, qty: 30 }, { line: 1, qty: 5 }, { line: 2, qty: 2 }]];
for (const sl of [rs, rsCredit, rsIns, rsSplit, rsVat, rsReward]) {
  for (const p of pickSets) run('planReturn', [sl, [], p, 0], () => returns.planReturn(sl, [], p, 0));
  // a second return after a first: the rest comes back to exactly zero
  const plan1 = returns.planReturn(sl, [], [{ line: 0, qty: 10 }, { line: 1, qty: 2 }], 0);
  const r1 = { id: 'r1', number: 'CN-1', ...returns.returnRecord(sl, plan1, { reason: 'Wrong strength', approvedBy: 'Mo' }) };
  run('returnRecord', [sl, [{ line: 0, qty: 10 }, { line: 1, qty: 2 }]], () => r1);
  run('returnable', [sl, [r1]], () => returns.returnable(sl, [r1]).map((x) => [x.line, x.sold, x.returned, x.left, x.step]));
  run('fullyReturned', [sl, [r1]], () => returns.fullyReturned(sl, [r1]));
  const rest = [{ line: 0, qty: 20 }, { line: 1, qty: 3 }, { line: 2, qty: 2 }];
  run('planReturn', [sl, [r1], rest, 0], () => returns.planReturn(sl, [r1], rest, 0));
  const plan2 = returns.planReturn(sl, [r1], rest, 0);
  const r2 = { id: 'r2', number: 'CN-2', ...returns.returnRecord(sl, plan2) };
  run('fullyReturned', [sl, [r1, r2]], () => returns.fullyReturned(sl, [r1, r2]));
  run('returnFindings', [r2, sl, [r1]], () => returns.returnFindings(r2, sl, [r1]));
}
run('planReturn', [{ ...rs, status: 'refunded' }, [], [{ line: 1, qty: 1 }], 0], () => returns.planReturn({ ...rs, status: 'refunded' }, [], [{ line: 1, qty: 1 }], 0));
run('returnsOf', [rs], () => returns.returnsOf(rs, [{ id: 'a', returnOf: 's1' }, { id: 'b', returnOf: 's2' }, { id: 'c', returnOf: 's1', deleted: true }, null, { id: 'd' }]).map((x) => x.id));
const badRet = { id: 'r9', returnOfNumber: 'R-0001', total: 500, paid: 0, items: [{ line: 1, id: 'p9', name: 'Other', price: 250, qty: 2 }, { line: 9, id: 'p1', qty: -1 }] };
run('returnFindings', [badRet, rs, []], () => returns.returnFindings(badRet, rs, []));
run('returnFindings', [badRet, null, []], () => returns.returnFindings(badRet, null, []));
run('returnFindings', [badRet, { ...rs, status: 'refunded' }, []], () => returns.returnFindings(badRet, { ...rs, status: 'refunded' }, []));

fs.writeFileSync(target, JSON.stringify({ source: 'DeeJayKyle/rxpos src/*.ts', cases }, null, 1) + '\n');
console.log(`${cases.length} cases → ${path.relative(process.cwd(), target)}`);
